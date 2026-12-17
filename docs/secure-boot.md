# Secure Boot on the boot2inference ISO

The ISO boots with UEFI Secure Boot enabled. You prepare the keys on the build machine
and enroll them one time on the target machine.

## Machines

- **Build machine**: runs `script/build`. It has the private keys. `script/build` reads
  them from 1Password.
- **Target machine**: the gaming PC. It gets the public enrollment files. The private
  keys are not necessary there.

## How it works

The ISO uses GRUB in the El Torito EFI image at `boot/efi.img`. The firmware verifies
two PE files: `EFI/BOOT/BOOTX64.EFI` and the kernel `bzImage`.

The boot chain is:

1. The firmware verifies `BOOTX64.EFI` against the keys in the Secure Boot database
   (`db`).
2. GRUB reads the kernel from the ISO9660 file system and asks the firmware to load it.
   The firmware verifies the signed `bzImage` against `db`.
3. The kernel starts the NixOS stage 1.

Three changes make this work:

- `overlays/default.nix` wraps `grub-mkimage`. The wrapper adds `--disable-shim-lock`.
  Stock GRUB registers the `shim_lock` verifier when Secure Boot is on. That verifier
  calls the shim protocol, but the ISO has no shim. Without the opt-out header GRUB
  fails with `shim protocols not found`. The header makes GRUB return before it
  registers the verifier.
- `overlays/default.nix` also applies `overlays/grub-skip-lockdown-verifier.patch` to
  `grub2_efi`. The opt-out header does not stop GRUB from registering its lockdown
  verifier. That verifier sends kernel verification to another verifier. Without a shim
  none answers, and GRUB fails with `verification requested but nobody cares`. The patch
  makes the lockdown verifier skip the kernel instead.
- `hosts/boot2inference/secureboot.nix` lets the build replace the EFI image and the
  kernel with signed copies. It also exposes the unsigned `efi.img` and `bzImage` as
  `system.build.signingInputs` for the signing step.

The kernel must be signed. GRUB uses the firmware `LoadImage` function to load the
kernel. With Secure Boot on, the firmware loads only a signed image.

`script/build` runs three steps:

1. Build `system.build.signingInputs`. It contains `efi.img` (about 2 MB) and `bzImage`.
2. Run `nix run .#sign-image` to sign `EFI/BOOT/BOOTX64.EFI` inside the image and
   `bzImage` with `sbsign`. The package supplies `mtools` and `sbsigntool`. It writes
   the signed files to a directory.
3. Build the ISO with `B2I_SIGNED_DIR` set to the signed directory.

The module passes the signed files to `make-iso9660-image.nix` through `builtins.path`,
so the signed file becomes a normal store path. The ISO build writes the large image one
time. There is no 58 GB repack step.

## What is verified

The firmware verifies the boot loader and the kernel against `db`. GRUB does not run its
own check on the kernel. The `--disable-shim-lock` header turns off the `shim_lock`
verifier, and the overlay patch turns off the lockdown verification request. The initrd
and the squashfs root are not verified. This is enough to boot with Secure Boot on, but
it is not a full verified chain, and it has no TPM measurements. A Microsoft-signed shim
and a MOK key do not verify the initrd or the squashfs root. For more coverage, use a
signed UKI or dm-verity, and measured boot with a TPM.

The kernel starts with Secure Boot active. The nixpkgs kernel for this target does not
set `CONFIG_LOCK_DOWN_IN_EFI_SECURE_BOOT`, so lockdown stays off and the unsigned kernel
modules load.

## Prepare the keys on the build machine

The keys come from `sbctl`. The build needs the database key and certificate. The target
needs the signed enrollment files. Keep the Microsoft keys, or Windows stops booting.

Run:

```console
script/secureboot-keys
```

The script does these steps:

1. Creates the keys with `sbctl create-keys` in `build` in the project directory if
   `build/keys/db/db.key` does not exist. Set `B2I_SB_KEY_DIR` to use another directory.
   `build` is in `.gitignore`.
2. Exports `PK.auth`, `KEK.auth`, and `db.auth` with `sbctl enroll-keys --microsoft
   --export auth`.
3. Creates the 1Password item `boot2inference-secureboot` in the `Private` vault:
   - Field `db key` (concealed) and field `db cert` (text).
   - Documents `PK.auth`, `KEK.auth`, and `db.auth`.
4. Prints the reference for the key.

Set `B2I_SB_VAULT` or `B2I_SB_ITEM` to use another vault or item name. If the item
exists, set `B2I_SB_FORCE=1` to delete it and create it again.

The script does not use `--firmware-builtin`. That option reads the firmware of this
machine, and this machine is not the target.

Check that the build can read the key and certificate:

```console
op read "op://Private/boot2inference-secureboot/db key" | head -n 1
op read "op://Private/boot2inference-secureboot/db cert" | head -n 1
```

## Enroll the keys on the target machine

1. Download `PK.auth`, `KEK.auth`, and `db.auth` from 1Password. Copy them to a FAT32
   USB stick.

2. Reboot the target machine into the firmware setup menu. Put Secure Boot in Setup
   Mode. The menu name differs by vendor. Use an option that clears only the Secure Boot
   keys or enters Setup Mode. Some "Erase all Secure Boot settings" options also erase
   the `dbx` revocation list. Check that `dbx` still has entries after this step.

3. Use the firmware key management to enroll the files in this order:

   - Signature Database (db): `db.auth`
   - Key Exchange Key (KEK): `KEK.auth`
   - Platform Key (PK): `PK.auth`

   Use "Append" for db and KEK if the menu offers both. Append keeps the keys that the
   target already has. Use "Replace" for PK. Enroll PK last, because writing PK leaves
   Setup Mode.

4. Set Secure Boot back to enabled. The Microsoft certificates are in `db.auth` and
   `KEK.auth`, and the append action keeps the OEM keys. Windows still boots.

## Build on the build machine

`script/build` reads the database key and certificate from 1Password:

```console
op://Private/boot2inference-secureboot/db key
op://Private/boot2inference-secureboot/db cert
```

To use another item, set `B2I_SB_KEY_REF` and `B2I_SB_CERT_REF`. To use local files, set
both `B2I_SB_KEY` and `B2I_SB_CERT`.

```console
script/build
script/flash-iso
```

The first build after this change rebuilds GRUB from source. Later builds reuse it.

## Check the result

Boot the USB. Then run:

```console
bootctl status
```

`Secure Boot: enabled (user)` means the firmware verified the boot loader.

## BitLocker

New Secure Boot keys change the PCR7 measurement. If Windows uses BitLocker, suspend it
before you enroll the keys, and resume it after the first Windows boot. Keep the
recovery key ready.

## Troubleshooting

- `Verification failed: (0x1A) Security Violation` — the firmware does not trust
  `BOOTX64.EFI`. The key is not enrolled, or the ISO is not the signed one.
- `shim protocols not found` from GRUB — the `grub2_efi` overlay did not apply. Check
  that `flake.nix` imports `./overlays`.
- `verification requested but nobody cares` from GRUB, then `you need to load the kernel
  first` — the lockdown verifier patch did not apply. Check that
  `grub-skip-lockdown-verifier.patch` is in the `grub2_efi` patch list.
- `loader/efi/linux.c:grub_arch_efi_linux_boot_image:227:cannot load image` — the
  firmware refused to load the kernel. The kernel is not signed, or the signature is not
  from a key in `db`. Check that `B2I_SIGNED_DIR` is set and contains `efi.img` and
  `bzImage`.
- `op read` fails — check the item name and the field names in 1Password.
- `cannot read the Secure Boot key` — set `B2I_SB_KEY_REF` and `B2I_SB_CERT_REF`, or set
  both local paths.
- A firmware reset or update erased your keys — enroll them again.
