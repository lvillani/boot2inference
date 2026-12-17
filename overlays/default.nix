# Make GRUB load the signed kernel without a shim under Secure Boot.
#
# Stock GRUB registers the shim_lock verifier under Secure Boot, which needs a
# shim protocol that the ISO does not have. The grub-mkimage wrapper adds
# --disable-shim-lock to turn it off.
#
# GRUB's lockdown verifier still defers kernel verification to shim_lock, so
# patch it to skip that request as well.
final: prev: {
  grub2_efi = prev.grub2_efi.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./grub-skip-lockdown-verifier.patch ];
    postInstall = (old.postInstall or "") + ''
      mv $out/bin/grub-mkimage $out/bin/grub-mkimage.real
      cat > $out/bin/grub-mkimage <<EOF
      #!${prev.runtimeShell}
      exec $out/bin/grub-mkimage.real --disable-shim-lock "\$@"
      EOF
      chmod +x $out/bin/grub-mkimage
    '';
  });
}
