{
  lib,
  modulesPath,
  username,
  ...
}:

{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
  ];

  boot.initrd.availableKernelModules = [
    "uhci_hcd"
    "ehci_pci"
    "ahci"
    "virtio_pci"
    "sr_mod"
    "virtio_blk"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-amd" ];
  boot.extraModulePackages = [ ];

  # One btrfs on a thick LV (PVE storage asgard); grow with
  # `qm disk resize` then `btrfs filesystem resize max /`.
  fileSystems =
    let
      btrfs = subvol: {
        device = "/dev/disk/by-uuid/fae3a88f-ffdf-4324-b3d4-3f62ab667837";
        fsType = "btrfs";
        options = [
          "subvol=${subvol}"
          "compress=zstd:1"
          "noatime"
          "discard=async"
        ];
      };
    in
    {
      "/" = btrfs "@";
      "/nix" = btrfs "@nix";
      # sops-nix reads age.keyFile from /home during activation, before
      # systemd mounts; keep the subvolume in initrd.
      "/home" = btrfs "@home" // {
        neededForBoot = true;
      };
      # Own subvolume so a root rollback keeps the logs of the broken period.
      "/var/log" = btrfs "@log" // {
        neededForBoot = true;
      };
      "/var/lib/docker" = btrfs "@docker";
      # btrbk snapshots @ and @home every 15 minutes, which pins deleted
      # build output for a day. Build caches live in their own top-level
      # subvolume so no snapshot ever holds them. nofail because losing the
      # subvolume only costs rebuilds, not the boot.
      "/home/${username}/.cache/build" = btrfs "@cache" // {
        options = (btrfs "@cache").options ++ [ "nofail" ];
      };
      "/boot" = {
        device = "/dev/disk/by-uuid/5A44-A92C";
        fsType = "vfat";
        options = [
          "fmask=0077"
          "dmask=0077"
        ];
      };
    };

  swapDevices = [ ];

  # virtio-blk carries no rotational hint, so the kernel treats vd* as spinning.
  services.udev.extraRules = ''
    ACTION=="add|change", KERNEL=="vd[a-z]", ATTR{queue/rotational}="0"
  '';

  boot.kernel.sysctl = {
    # Start reclaim early enough to leave headroom for atomic allocations.
    "vm.watermark_scale_factor" = 125;
    # Boost reclaim can only evict file pages and raises the min watermark.
    "vm.watermark_boost_factor" = 0;
  };

  networking.useDHCP = lib.mkDefault true;

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
