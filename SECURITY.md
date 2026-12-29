# Security

Please do not open a public issue for a security problem.

Report it privately here: https://github.com/eliperkins/t2linux-proxmox/security/advisories/new

There is no long-lived signing key. Each package is signed during the build with a
short-lived certificate tied to the workflow's OIDC identity. `install-kernel.sh`
checks that a package was built by `build.yml`, from the `main` branch, at the tagged
commit, before it installs anything.
