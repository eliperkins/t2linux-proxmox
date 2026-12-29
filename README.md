# Proxmox kernel for T2 Macs

Builds the Proxmox VE 9 kernel with the [t2linux](https://wiki.t2linux.org/) patches.
A fork of [antiremy/t2linux-proxmox](https://github.com/antiremy/t2linux-proxmox), which was made for a
late 2018 Mac mini (Macmini8,1). Its patches have also been tested on MacBookPro15,3.

The result is a Proxmox kernel named `7.0.14-30-pve-t2`.
It adds T2 support: the `apple-bce` driver (audio, internal USB), fan control
through `applesmc`, Bluetooth, and the APFS driver. It also has the t2linux
patch that turns on Bluetooth for the 2019 Mac Pro.

## What is here

| File | What it does |
| --- | --- |
| `config.env` | Which Proxmox kernel and t2linux patch commits to use |
| `config-t2.opts` | Kernel options turned on for T2 hardware |
| `patches/` | Fixed copies of t2linux patches. A file here replaces the t2linux file with the same name |
| `build.sh` | Fetches sources, adds patches, builds `.deb` files into `out/` |
| `Dockerfile` | The Debian trixie build image, pinned by digest |
| `docker-build.sh` | Runs `build.sh` in that image |
| `install-kernel.sh` | Verifies a release, then installs it on a Proxmox server |
| `.github/workflows/build.yml` | Builds, signs and publishes a candidate release |
| `.github/workflows/keep-ccache.yml` | Touches the build's ccache twice a week so GitHub does not delete it |
| `check-upstream.sh` | Moves `config.env` to the newest Proxmox kernel release |
| `.github/workflows/check-upstream.yml` | Runs `check-upstream.sh` daily and proposes updates |

## How updates flow

1. Every day, "Check upstream" looks for a new release commit in the Proxmox kernel repo.
2. If there is one, it pushes an `upstream/<version>` branch, starts a test build and opens an issue.
3. You review the change and merge it. Nothing merges by itself.
4. The build on `main` is signed and published as a prerelease: a candidate.
5. `install-kernel.sh install` verifies it and uses it for the next start only.
6. After a good start, `install-kernel.sh promote` makes it the default and marks the release stable.

If Proxmox moves to a new Linux version (like 7.0 to 7.1), the check opens an
issue instead. The t2linux patches must be picked by hand for that.
If a build fails, the workflow opens an issue.

## Build

A kernel build takes about 2.5 hours on GitHub's 4 core runner and needs about 30 GB of disk.
It must build on an x86_64 (amd64) machine.

Builds use ccache. When only a little source changed since the last build, the next one is much faster.
On GitHub the cache is saved after each build. With Docker it lives in the `t2pve-ccache` volume.

### Option 1: GitHub Actions (best on an Apple Silicon Mac)

1. Push this repo to GitHub.
2. Go to Actions, pick "Build kernel", press "Run workflow".
3. When it ends, the `.deb` files are on the Releases page.

### Option 2: On the Mac mini, after Proxmox is installed

```sh
apt install git
git clone <this repo> && cd t2linux-proxmox
./build.sh
```

### Option 3: Any amd64 machine with Docker

```sh
./docker-build.sh
```

### Quick patch check

To see if all patches apply, without a full build:

```sh
./docker-build.sh prepare
# On Apple Silicon, use the native arch so it is fast:
PLATFORM=linux/arm64 ./docker-build.sh prepare
```

To also compile the folders the t2 patches touch (about 15 minutes on 4 cores):

```sh
./docker-build.sh check
```

A full build runs this check first, so a broken patch fails early.

## Install Proxmox on the Mac mini

1. Boot macOS Recovery (hold Cmd+R at power on).
2. Open Utilities > Startup Security Utility.
   - Secure Boot: **No Security**
   - External Boot: **Allow booting from external media**
3. Write the Proxmox VE 9 ISO to a USB stick.
4. Plug in a USB keyboard. Hold **Option** at power on and pick "EFI Boot".
5. Install Proxmox as usual. The stock kernel sees the internal SSD and Ethernet.

## Install the T2 kernel

Run this on your own computer, with [`gh`](https://cli.github.com/) logged in and root SSH access to the server:

```sh
./install-kernel.sh install root@<server>    # newest release, for the next start only
# restart the server and check it, then:
./install-kernel.sh promote root@<server>
```

If the new kernel hangs, turn the machine off and on, then pick another kernel under "Advanced options" in the
boot menu. Proxmox only clears the one-time choice after a successful start, so it would otherwise try the same
kernel again.
Use `SSH_OPTS="-i ~/.ssh/key"` for extra ssh options.

### How packages are signed

There is no signing key to store or leak. The build job runs third-party code, so it gets no secrets and
no write access. A separate job signs the packages using GitHub's OIDC identity and a short-lived
[Sigstore](https://www.sigstore.dev/) certificate. The installer accepts a package only if it was built by
`build.yml`, from `main`, at the tagged commit, on a GitHub-hosted runner.

To check a downloaded package yourself:

```sh
gh attestation verify <file>.deb --repo eliperkins/t2linux-proxmox \
  --signer-workflow eliperkins/t2linux-proxmox/.github/workflows/build.yml \
  --source-ref refs/heads/main
```

This proves where a package was built. It does not prove that the patches are free of bugs.

### Kernel command line

t2linux asks for `intel_iommu=on iommu=pt pcie_ports=compat`. The MacBookPro15,3 starts and runs without
them. `pcie_ports=compat` turns off PCIe hotplug, which Thunderbolt docks may need.

- **GRUB** (ext4 or LVM install): add them to `GRUB_CMDLINE_LINUX_DEFAULT`
  in `/etc/default/grub`, then run `update-grub`.
- **systemd-boot** (ZFS install): add them to the line in `/etc/kernel/cmdline`,
  then run `proxmox-boot-tool refresh`.

### Load the T2 driver

```sh
echo apple-bce > /etc/modules-load.d/t2.conf
reboot
```

### Check it works

```sh
uname -r                 # 7.0.14-30-pve-t2
lsmod | grep apple_bce
ls /sys/devices/platform/applesmc.768/ 2>/dev/null || ls /sys/bus/acpi/drivers/applesmc/
```

### Fans

The fans run slow and the Mac mini can get hot under load.
Set up `t2fanrd` with the [t2linux fan guide](https://wiki.t2linux.org/guides/fan/).

### Wi-Fi and Bluetooth

They need firmware copied from macOS. See the
[t2linux Wi-Fi and Bluetooth guide](https://wiki.t2linux.org/guides/wifi-bluetooth/).
Most servers use Ethernet, so this is optional.

## Update by hand

New Proxmox kernels are proposed automatically. Do this for a new Linux version, or to rebuild.

1. Find the new commit in the [Proxmox kernel repo](https://git.proxmox.com/?p=pve-kernel.git).
2. Set `PVE_KERNEL_REF` and `PVE_KERNEL_VERSION` in `config.env`, and set `T2_REL=1`.
   To rebuild the same kernel with new t2 patches, bump `T2_REL` instead.
3. If Proxmox moved to a new Linux version (like 7.0 to 7.1), set
   `T2_PATCHES_REF` to the last t2linux commit made for that version.
   Look at the history of the `version` file in
   [linux-t2-patches](https://github.com/t2linux/linux-t2-patches/commits/main/version).
4. Run the quick patch check.
5. If a patch fails, make a fixed copy in `patches/` with the same name.
   If the fixes in `patches/` are no longer needed, delete them.
6. Build.

## Remove

```sh
proxmox-boot-tool kernel unpin
apt remove 'proxmox-kernel-*-pve-t2' 'proxmox-headers-*-pve-t2'
```

## Credits

- [antiremy/t2linux-proxmox](https://github.com/antiremy/t2linux-proxmox), the project this is forked from
- [t2linux](https://github.com/t2linux/linux-t2-patches) for the patches
- [Proxmox](https://git.proxmox.com/?p=pve-kernel.git) for the kernel packaging
- [AdityaGarg8/pve-edge-kernel-t2](https://github.com/AdityaGarg8/pve-edge-kernel-t2), which showed the way
