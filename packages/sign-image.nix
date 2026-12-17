{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "sign-image";
  runtimeInputs = [
    pkgs.mtools
    pkgs.sbsigntool
  ];
  text = ''
    if [ "$#" -ne 4 ]; then
      echo "Usage: sign-image <inputs-dir> <output-dir> <key> <cert>" >&2
      exit 2
    fi

    inputs="$1"
    output="$2"
    key="$3"
    cert="$4"

    efi_input="$inputs/efi.img"
    kernel_input="$inputs/bzImage"

    if [ ! -r "$efi_input" ] || [ ! -r "$kernel_input" ]; then
      echo "Error: $inputs must contain efi.img and bzImage" >&2
      exit 1
    fi

    mkdir -p "$output"

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT

    cp "$efi_input" "$output/efi.img"
    chmod u+w "$output/efi.img"

    mcopy -o -n -i "$output/efi.img" ::/EFI/BOOT/BOOTX64.EFI "$work/BOOTX64.EFI"
    sbsign --key "$key" --cert "$cert" --output "$work/BOOTX64.EFI.signed" "$work/BOOTX64.EFI"
    mcopy -o -i "$output/efi.img" "$work/BOOTX64.EFI.signed" ::/EFI/BOOT/BOOTX64.EFI
    sbsign --key "$key" --cert "$cert" --output "$output/bzImage" "$kernel_input"
  '';
}
