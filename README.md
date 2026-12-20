# deployShellPractice

A POSIX `sh` deployment script that fetches a `deployment.zip` from
Server 1, deploys each Spring Boot component to its application server
over SCP, restarts it over SSH, and verifies it with `curl`.

| Component  | Server  | Port |
|------------|---------|------|
| component1 | server2 | 8081 |
| component2 | server3 | 8082 |
| component3 | server4 | 8083 |

The components themselves live in a separate project,
[springBootDeployPractice](https://github.com/PCYChen/springBootDeployPractice),
which builds `deployment.zip`:

```text
deployment.zip
├── component1/  (app.jar, start.sh, stop.sh)
├── component2/  (app.jar, start.sh, stop.sh)
└── component3/  (app.jar, start.sh, stop.sh)
```

Each component answers `GET /test` with `success`.

## Configuration

All server names, ports and paths are in `deploy.conf`:

```ini
server1.host=server1
server1.package_path=C:/DEV/springBootDeployPractice/deployment.zip

component1.server=server2
component1.port=8081
component1.remote_dir=servers/server2/app/component1
```

`deploy.sh` parses `deploy.conf` as `key=value` lines; it never executes
the config file as shell code.

In this setup Server 1 is the Windows machine where `deployment.zip` is
built, and `deploy.sh` runs on Ubuntu (WSL) and fetches the zip from
Windows over SCP — so `package_path` is a Windows path written with
forward slashes. Windows needs the OpenSSH Server feature installed and
the `sshd` service running.

Server names are SSH host aliases from `~/.ssh/config` on the Ubuntu
machine, so the same script works against real hosts by changing
`HostName` there:

```text
# Server 1: Windows. From WSL, the Windows host is the default gateway
# (`ip route | grep default`); that IP can change after a reboot.
Host server1
    HostName <windows-ip>
    User <windows-user>
    IdentityFile ~/.ssh/id_ed25519

# Servers 2-4: for local practice, one Ubuntu machine SSHing to itself
Host server2 server3 server4
    HostName 127.0.0.1
    User <your-user>
    IdentityFile ~/.ssh/id_ed25519
```

For local practice, server2–server4 can all point to `127.0.0.1` (one
Ubuntu machine with `openssh-server` installed), with the
`~/servers/server2` … `~/servers/server4` folders standing in for the
three application servers. The SCP transfers and remote SSH commands
are real either way. To move to a real server later, change its
`HostName` (and `remote_dir` in `deploy.conf` if the path differs);
`deploy.sh` itself does not change.

Note for Windows: if the Windows account belongs to the Administrators
group, OpenSSH reads keys from
`C:\ProgramData\ssh\administrators_authorized_keys`, not from
`C:\Users\<user>\.ssh\authorized_keys`.

## Prerequisites

- `sh`, `ssh`, `scp`, `unzip`, `curl` on the machine running `deploy.sh`
- OpenSSH Server running on the Windows machine (Server 1)
- SSH key access to `server1` … `server4`
- JDK 17 or newer and `curl` on each application server

## Usage

```sh
chmod +x deploy.sh

# Fetch deployment.zip from Server 1, deploy all, restart and verify each
./deploy.sh deploy all

# Deploy a single component
./deploy.sh deploy component1

# Remote lifecycle control
./deploy.sh component1 status
./deploy.sh component1 stop
./deploy.sh component1 start
./deploy.sh component1 restart
```

Deployment flow per component:

1. Check the unzipped package: if `componentN/app.jar` is missing, the
   component is skipped with a warning and the others continue.
2. SCP `app.jar`, `start.sh` and `stop.sh` from the package to the
   component's `remote_dir` on its server.
3. Restart over SSH: stop first if `app.pid` exists, then start.
4. `start.sh` runs `app.jar` with `nohup`, records the PID, and only
   reports success after `GET /test` returns `success` (retrying for up
   to 30 seconds).

Every step is logged to `deploy.log`; failures print `[ERROR]` and exit
with code 1.
