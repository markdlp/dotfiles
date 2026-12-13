{ ... }:

{
  flake.modules.nixos.hardware-storage =
    { config, pkgs, ... }:
    {
      # --- NTFS FILESYSTEM & UDISKS2 SUPPORT ---
      boot.supportedFilesystems = [ "ntfs" ];
      services.udisks2.enable = true;

      # Expose ntfs-3g and diagnostic utilities (ntfsinfo, ntfsfix, ntfslabel) on PATH
      environment.systemPackages = with pkgs; [
        ntfs3g
      ];

      # Configure udisks2 to prefer battle-tested FUSE ntfs-3g ("ntfs" -> mount.ntfs)
      # with user ownership and Windows/GNOME interoperability flags, while strictly
      # avoiding unsafe dirty-volume overrides (no force / no remove_hiberfile).
      environment.etc."udisks2/mount_options.conf".text = ''
        [defaults]
        # Prefer ntfs-3g (via mount.ntfs) over in-kernel ntfs3 for dual-boot external HDDs
        ntfs_drivers=ntfs,ntfs3

        # Default options for ntfs-3g:
        # - uid=$UID,gid=$GID: owned by the mounting user (mark) for full RW & GNOME Trash
        # - dmask=0022,fmask=0133: 755 dirs, 644 files (prevents marking every file executable)
        # - windows_names: blocks filenames illegal on Windows (:, *, ?, trailing dots/spaces)
        # - hide_hid_files: hides Windows Hidden system clutter ($RECYCLE.BIN, System Volume Information)
        #   from directory listings while preserving direct path access (e.g. .../AppData/...)
        # - hide_dot_files: sets the Windows Hidden attribute on created Linux dotfiles (.Trash-1000)
        ntfs:ntfs_defaults=uid=$UID,gid=$GID,dmask=0022,fmask=0133,windows_names,hide_hid_files,hide_dot_files
        ntfs:ntfs_allow=uid=$UID,gid=$GID,umask,dmask,fmask,locale,norecover,ignore_case,windows_names,compression,nocompression,big_writes,hide_hid_files,hide_dot_files

        # Fallback defaults if ntfs3 is ever invoked (strictly no force; hide_hid_files is ntfs-3g-only)
        ntfs:ntfs3_defaults=uid=$UID,gid=$GID,dmask=0022,fmask=0133,windows_names,hide_dot_files
        ntfs:ntfs3_allow=uid=$UID,gid=$GID,umask,dmask,fmask,iocharset,discard,nodiscard,sparse,nosparse,hidden,nohidden,sys_immutable,nosys_immutable,showmeta,noshowmeta,prealloc,noprealloc,hide_dot_files,nohide_dot_files,windows_names,nocase,acl
      '';

      # Reload udisks2 automatically whenever mount_options.conf changes on rebuild
      systemd.services.udisks2.restartTriggers = [
        config.environment.etc."udisks2/mount_options.conf".source
      ];

      # --- PRE-SLEEP SAFE UNMOUNT HOOK ---
      # Sync and cleanly unmount idle removable NTFS volumes under /run/media/ before
      # deep sleep (S3) so USB power loss during suspend cannot dirty the NTFS journal.
      # Skips busy volumes gracefully without ever blocking suspend.
      systemd.services.ntfs-pre-sleep-unmount = {
        description = "Sync and cleanly unmount idle NTFS volumes under /run/media before sleep";
        wantedBy = [ "sleep.target" ];
        before = [ "sleep.target" ];
        unitConfig.StopWhenUnneeded = true;
        path = with pkgs; [
          coreutils
          util-linux
          config.services.udisks2.package
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = false;
          TimeoutStartSec = "30s";
        };
        script = ''
          set -uo pipefail

          # Flush dirty page-cache buffers even if a volume ends up busy and is skipped
          sync

          # findmnt -rn uses space as column delimiter and escapes spaces inside targets as \x20.
          # ntfs-3g mounts appear as fstype "fuseblk", so verify the backing block device via lsblk.
          findmnt -rn -o SOURCE,TARGET,FSTYPE | while read -r source target fstype; do
            [ -n "$source" ] || continue
            [ -n "$target" ] || continue

            case "$target" in
              /run/media/*) ;;
              *) continue ;;
            esac

            [ -b "$source" ] || continue

            dev_fstype=""
            case "$fstype" in
              ntfs | ntfs3)
                dev_fstype="ntfs"
                ;;
              fuseblk)
                dev_fstype="$(lsblk -ndo FSTYPE "$source" 2>/dev/null || true)"
                ;;
              *)
                continue
                ;;
            esac

            if [ "$dev_fstype" != "ntfs" ]; then
              continue
            fi

            echo "Pre-sleep: unmounting idle NTFS volume $source ($target)..."
            if udisksctl unmount --no-user-interaction -b "$source"; then
              echo "Pre-sleep: cleanly unmounted $source ($target)."
            else
              echo "Pre-sleep: skipped $source ($target) (busy or open files); buffers synced."
            fi
          done

          exit 0
        '';
      };
    };
}
