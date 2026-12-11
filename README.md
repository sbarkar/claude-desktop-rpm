# claude-desktop-rpm

[![CI](https://github.com/sbarkar/claude-desktop-rpm/actions/workflows/ci.yml/badge.svg)](https://github.com/sbarkar/claude-desktop-rpm/actions/workflows/ci.yml)

Anthropic's official Claude Desktop for Linux, as a native, signed RPM for
**openSUSE Tumbleweed**, at most about two hours behind upstream.

Anthropic publishes the Linux beta only as a `.deb` for Ubuntu and Debian. This
project turns that exact `.deb` into an RPM on your own machine and serves it
from a local zypper repository, so updates arrive with `zypper dup` like any
other package.

## Design principles

1. **Never modify Anthropic's code.** Every file from the official `.deb` ships
   byte-identical. `verify-payload.sh` enforces this before anything is
   published. With no patches, upstream changes have nothing to break.
   (Community repackages that patch the app's bundled JavaScript stall when
   upstream code moves.)
2. **Verify the whole chain of trust.** Pinned key fingerprint, signed
   `Release` file, expiry check, `Packages` hash, `.deb` hash. Any mismatch
   stops the run.
3. **Build where you install.** The RPM is built in a rootless openSUSE
   Tumbleweed container with networking off, so auto-generated dependencies
   use Tumbleweed's real package names.
4. **Stay native.** A real RPM in a signed zypper repo. No wrapper launcher, no
   changed defaults: the app runs as Anthropic ships it (native Wayland,
   Chromium sandbox on).
5. **Distribute nothing.** This repository holds build scripts only. Built
   RPMs stay on the machine that built them.

## How it works

```mermaid
flowchart LR
    T[systemd user timer<br/>every 2 h] --> F
    subgraph host [your machine]
      F[fetch-official-deb.sh<br/>verify signature + hashes] -->|new version| B
      subgraph c [Tumbleweed container, no network]
        B[build-rpm.sh<br/>rpmbuild] --> V[verify-payload.sh<br/>byte-identical?]
      end
      V --> S[sign RPM + repo metadata<br/>local key]
      S --> R[(local zypper repo)]
    end
    A[(Anthropic apt repo<br/>downloads.claude.ai)] --> F
    R --> Z[zypper dup]
    V -. failure .-> N[desktop notification]
```

## What the package adds

The RPM carries the official files plus only what a Debian install gets from
Anthropic's maintainer scripts, or what openSUSE needs to match Debian's layout:

| Addition | Why |
|---|---|
| `/usr/share/OVMF/OVMF_{CODE,VARS}.fd` → `qemu-ovmf-x86_64` images | Cowork's VM looks for UEFI firmware only at Debian's paths. |
| AppArmor `userns` profile (AppArmor 4 only) | Same profile Anthropic's `postinst` writes. |
| MIME types, GNOME search provider | Written by Anthropic's `postinst`; shipped here as owned files instead. |
| `Obsoletes: claude-desktop-unofficial` | Replaces the aaddrick/claude-desktop-debian package on upgrade. |

Left out: Anthropic's apt repository registration and unattended-upgrades config.

The update job also keeps the last 10 versions of
`~/.config/Claude/claude_desktop_config.json`, as a safety net against a known
upstream bug that can wipe the MCP configuration.

## Install

Requirements: openSUSE Tumbleweed (x86_64) with `podman` and `gpg2`. The build
tools live in the container.

```sh
git clone https://github.com/sbarkar/claude-desktop-rpm ~/code/claude-desktop-rpm
~/code/claude-desktop-rpm/install.sh
```

`install.sh` builds the first RPM, enables the timer and prints three root
commands that add the local repository and install the package:

```sh
sudo rpm --import ~/.local/share/claude-desktop-rpm/repo/RPM-GPG-KEY-claude-desktop-rpm
sudo zypper ar -f -p 90 dir:$HOME/.local/share/claude-desktop-rpm/repo claude-desktop-local
sudo zypper in claude-desktop
```

## Operate

| Task | Command |
|---|---|
| Logs | `journalctl --user -u claude-desktop-rpm` |
| Check now | `systemctl --user start claude-desktop-rpm` |
| Rebuild current version | `./update.sh --force` |
| Roll back (last 3 versions kept) | `sudo zypper in --oldpackage claude-desktop-<version>` |
| Uninstall | `systemctl --user disable --now claude-desktop-rpm.timer && sudo zypper rm claude-desktop && sudo zypper rr claude-desktop-local` |

A failed run raises a desktop notification. Nothing is published until every
check has passed, so a failure only means you stay on the previous version.

## Security model

- **Upstream trust** is anchored in Anthropic's signing key, pinned by
  fingerprint (`31DD DE24 DDFA B679 F42D 7BD2 BAA9 29FF 1A7E CACE`, as published
  in [Anthropic's docs](https://code.claude.com/docs/en/desktop-linux)).
- **Builds** run rootless, with `--network=none`, from read-only mounts.
- **Local signing**: a dedicated key in `~/.local/share/claude-desktop-rpm/`
  signs the RPMs and `repomd.xml`. It has no passphrase so the timer can run
  unattended. It is trusted only for this one repository, on a single-user
  workstation.
- **Root** is needed only for the one-time `zypper` setup and for installs.
  The automation itself never runs as root.

## CI

On every push and weekly, GitHub Actions run ShellCheck and a full build
against the newest official release in a Tumbleweed container: verify, build, payload-identity
check, and a `zypper --dry-run` install to prove that dependencies resolve on
current Tumbleweed. CI publishes no artifacts.

## Layout

```
install.sh                    one-time setup
update.sh                     check, build, verify, sign, publish (run by the timer)
scripts/fetch-official-deb.sh verified download from Anthropic's apt repo
scripts/build-rpm.sh          .deb -> RPM (inside the container)
scripts/verify-payload.sh     official files must be byte-identical
packaging/claude-desktop.spec
container/Containerfile       Tumbleweed builder, rebuilt weekly or on change
keys/                         Anthropic's public signing key
systemd/                      user service + timer
```

## Limitations

- x86_64 only. Tested on Tumbleweed; Leap and other RPM distributions are untested.
- Claude Desktop for Linux is itself a beta, and Anthropic only tests it on
  Ubuntu and Debian.
- If Anthropic changes the `.deb` layout, the build fails loudly (notification,
  red CI) rather than shipping something half-working.

## License and disclaimer

The scripts in this repository are MIT-licensed. Claude Desktop is Anthropic's
proprietary software, covered by Anthropic's terms. This repository contains
and distributes none of it.

Not affiliated with or endorsed by Anthropic. "Claude" is a trademark of Anthropic, PBC.
