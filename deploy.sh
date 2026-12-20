#!/bin/sh
# deploy.sh - fetch deployment.zip from Server 1, deploy each component
#             to its application server, and control it remotely.
#
# Usage:
#   ./deploy.sh deploy [all | component1 | component2 | component3]
#   ./deploy.sh component1 start|stop|restart|status
#
# All server names, ports and paths come from deploy.conf next to this
# script. Server names are SSH host aliases from ~/.ssh/config, so the
# same script works against real hosts by changing HostName there.
# sh compatible: no bash-only features.

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CONFIG_FILE="$SCRIPT_DIR/deploy.conf"
LOG_FILE="$SCRIPT_DIR/deploy.log"
WORK_DIR="$SCRIPT_DIR/.deploy-work"

log() {
    _level=$1; shift
    _msg="[$(date '+%Y-%m-%d %H:%M:%S')] [$_level] $*"
    echo "$_msg"
    echo "$_msg" >> "$LOG_FILE"
}

fail() {
    log "ERROR" "$*"
    exit 1
}

# get_config KEY : print the value of KEY from deploy.conf.
# The file is parsed as key=value lines, never executed as shell code.
get_config() {
    _value=$(grep "^$1=" "$CONFIG_FILE" | head -n 1 | cut -d= -f2-)
    if [ -z "$_value" ]; then
        echo "[ERROR] missing config: $1" >&2
        return 1
    fi
    echo "$_value"
}

# check_component COMPONENT : known components only
check_component() {
    case "$1" in
        component1|component2|component3) return 0 ;;
        *)
            echo "[ERROR] unknown component: '$1'" >&2
            return 1
            ;;
    esac
}

# fetch_package : scp deployment.zip from Server 1 and unzip it locally
fetch_package() {
    _host=$(get_config "server1.host") || exit 1
    _path=$(get_config "server1.package_path") || exit 1
    rm -rf "$WORK_DIR"
    mkdir -p "$WORK_DIR" || fail "cannot create $WORK_DIR"
    log "INFO" "fetching deployment.zip from $_host:$_path ..."
    scp "$_host:$_path" "$WORK_DIR/deployment.zip" \
        || fail "scp from $_host failed"
    unzip -o -q "$WORK_DIR/deployment.zip" -d "$WORK_DIR" \
        || fail "unzip deployment.zip failed"
    log "INFO" "package fetched and unzipped"
}

# deploy_one COMPONENT : if the zip contains this component, send it to
# its server (from deploy.conf), restart it and verify with curl.
# A component missing from the zip is skipped, not an error.
deploy_one() {
    _component=$1
    check_component "$_component" || exit 1

    if [ ! -f "$WORK_DIR/$_component/app.jar" ]; then
        log "WARN" "$_component not in deployment.zip, skipped"
        return 0
    fi

    _server=$(get_config "$_component.server") || exit 1
    _port=$(get_config "$_component.port") || exit 1
    _dest=$(get_config "$_component.remote_dir") || exit 1

    log "INFO" "deploying $_component to $_server:$_dest ..."
    ssh "$_server" "mkdir -p $_dest" \
        || fail "cannot create $_dest on $_server"
    scp "$WORK_DIR/$_component/app.jar" \
        "$WORK_DIR/$_component/start.sh" \
        "$WORK_DIR/$_component/stop.sh" \
        "$_server:$_dest/" \
        || fail "scp $_component to $_server failed"
    ssh "$_server" "chmod +x $_dest/start.sh $_dest/stop.sh" \
        || fail "chmod failed on $_server"

    # Restart: stop first if it is already running, then start.
    # start.sh only reports success after GET /test returns "success".
    if ssh "$_server" "test -f $_dest/app.pid"; then
        log "INFO" "$_component is running, stopping it first ..."
        ssh "$_server" "sh $_dest/stop.sh $_port" \
            || fail "$_component failed to stop on $_server"
    fi
    ssh "$_server" "sh $_dest/start.sh $_port" \
        || fail "$_component failed to start on $_server"
    log "INFO" "$_component deployed and restarted on $_server"
}

deploy_all() {
    fetch_package
    for _c in component1 component2 component3; do
        deploy_one "$_c" || return 1
    done
    log "INFO" "deployment finished"
}

# lifecycle COMPONENT ACTION : remote start/stop/restart/status
lifecycle() {
    _component=$1
    _action=$2
    check_component "$_component" || exit 1
    _server=$(get_config "$_component.server") || exit 1
    _port=$(get_config "$_component.port") || exit 1
    _dest=$(get_config "$_component.remote_dir") || exit 1

    case "$_action" in
        start)
            log "INFO" "starting $_component on $_server ..."
            ssh "$_server" "sh $_dest/start.sh $_port" \
                || fail "$_component failed to start on $_server"
            log "INFO" "$_component started on $_server"
            ;;
        stop)
            log "INFO" "stopping $_component on $_server ..."
            ssh "$_server" "sh $_dest/stop.sh $_port" \
                || fail "$_component failed to stop on $_server"
            log "INFO" "$_component stopped on $_server"
            ;;
        restart)
            if ssh "$_server" "test -f $_dest/app.pid"; then
                lifecycle "$_component" stop
            else
                log "WARN" "$_component was not running; starting it anyway"
            fi
            lifecycle "$_component" start
            ;;
        status)
            _result=$(ssh "$_server" "curl -s http://localhost:$_port/test")
            if [ "$_result" = "success" ]; then
                log "INFO" "$_component is RUNNING on $_server (GET /test -> success)"
            else
                log "INFO" "$_component is NOT running on $_server"
            fi
            ;;
        *)
            fail "unknown action: '$_action' (expected start, stop, restart or status)"
            ;;
    esac
}

usage() {
    echo "Usage: $0 deploy [all|component1|component2|component3]"
    echo "       $0 <component1|component2|component3> {start|stop|restart|status}"
    exit 1
}

[ -f "$CONFIG_FILE" ] || fail "config file not found: $CONFIG_FILE"
[ $# -lt 2 ] && usage

if [ "$1" = "deploy" ]; then
    if [ "$2" = "all" ]; then
        deploy_all
    else
        fetch_package
        deploy_one "$2"
    fi
else
    lifecycle "$1" "$2"
fi
