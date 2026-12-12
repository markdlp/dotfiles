{ inputs, ... }:

{
  flake.modules.nixos.core-base =
    {
      config,
      pkgs,
      options,
      lib,
      ...
    }:
    let
      pkgsUnstable = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system};
    in
    {
      # --- NIX DAEMON & FLAKES ---
      nix.settings = {
        experimental-features = [
          "nix-command"
          "flakes"
        ];
        trusted-users = [
          "root"
          "mark"
        ];
      };

      # Weekly automated garbage collection
      nix.gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 5d";
      };

      # Allow proprietary software
      nixpkgs.config.allowUnfree = true;

      # --- TIME & LOCALIZATION ---
      # Hardware clock in local time prevents 2-hour backward clock jumps when dual-booting Windows
      time.hardwareClockInLocalTime = true;
      time.timeZone = "Europe/Athens";

      i18n.defaultLocale = "en_US.UTF-8";
      i18n.extraLocaleSettings = {
        LC_ADDRESS = "el_GR.UTF-8";
        LC_IDENTIFICATION = "el_GR.UTF-8";
        LC_MEASUREMENT = "el_GR.UTF-8";
        LC_MONETARY = "el_GR.UTF-8";
        LC_NAME = "el_GR.UTF-8";
        LC_NUMERIC = "el_GR.UTF-8";
        LC_PAPER = "el_GR.UTF-8";
        LC_TELEPHONE = "el_GR.UTF-8";
        LC_TIME = "el_GR.UTF-8";
      };

      # --- LOCAL DISCOVERY (mDNS) ---
      services.avahi = {
        enable = true;
        nssmdns4 = true;
      }
      // (
        if options.services.avahi ? settings then
          {
            settings.server.deny-interfaces = [
              "virbr*"
              "docker*"
            ];
            settings.publish = {
              publish-workstation = true;
              publish-addresses = true;
              disable-publishing = false;
            };
          }
        else
          {
            denyInterfaces = [
              "virbr*"
              "docker*"
            ];
            publish = {
              enable = true;
              addresses = true;
              workstation = true;
            };
          }
      );

      # Group required by network utilities and Avahi D-Bus policies
      users.groups.netdev = { };

      # --- SECURITY & PERMISSIONS ---
      security.sudo.wheelNeedsPassword = false;

      # Dynamic linking helper for unpatched pre-compiled binaries
      programs.nix-ld.enable = true;

      # --- COMMON CLI PACKAGES ---
      environment.systemPackages = with pkgs; [
        # Editors & viewers
        micro
        vim
        bat
        delta

        # Search & navigation
        ripgrep
        fd
        zoxide
        eza

        # System & monitoring
        btop
        dust
        duf
        procs
        fastfetch

        # Dev & text utilities
        git
        git-lfs
        gh
        pkgsUnstable.jujutsu
        nixfmt
        sd
        tealdeer
        viddy

        # Archives & networking utilities
        ouch
        unzip
        zip
        wget
        curl
        xh
        doggo

        # Secrets management & credentials (from nixpkgs-unstable so stable hosts like
        # body get SecretSpec 0.21+ with `-S/--scope`, `[providers.bw]`, and `as_path`)
        pkgsUnstable.bitwarden-cli
        pkgsUnstable.secretspec

        # Terminal capabilities (ensures xterm-kitty works over SSH on headless hosts)
        kitty.terminfo
      ];

      # --- SSH CLIENT HARDENING & SECRETSPEC EPHEMERAL KEY WIRING ---
      programs.ssh.extraConfig = lib.mkAfter ''
        # Prefer ephemeral zero-disk keys when injected via `secretspec run -S <scope>`
        Match host myWaist,waist.local exec "test -n \"$SSH_KEY_WAIST\""
          IdentityFile ''${SSH_KEY_WAIST}

        Match host mySkull,mySkull.local exec "test -n \"$SSH_KEY_SKULL\""
          IdentityFile ''${SSH_KEY_SKULL}

        Match host github.com exec "test -n \"$SSH_KEY_GITHUB\""
          IdentityFile ''${SSH_KEY_GITHUB}

        Match host aspire,srv.aspire.uowm.gr exec "test -n \"$SSH_KEY_ASPIRE\""
          IdentityFile ''${SSH_KEY_ASPIRE}

        Match host myHair,snf-889095.vm.okeanos.grnet.gr exec "test -n \"$SSH_KEY_HAIR\""
          IdentityFile ''${SSH_KEY_HAIR}

        Match host zafora,pleiades.ece.uowm.gr exec "test -n \"$SSH_KEY_ZAFORA\""
          IdentityFile ''${SSH_KEY_ZAFORA}

        # Standard host definitions & on-disk fallback keys
        Host myWaist waist.local
          HostName waist.local
          User mark
          IdentityFile ~/.ssh/id_myWaist
          IdentityFile ~/.ssh/id_ed25519

        Host mySkull mySkull.local
          HostName mySkull.local
          User mark
          IdentityFile ~/.ssh/id_mySkull

        Host myHair snf-889095.vm.okeanos.grnet.gr
          HostName snf-889095.vm.okeanos.grnet.gr
          User mark
          Port 4994
          IdentityFile ~/.ssh/id_myHair

        Host aspire srv.aspire.uowm.gr
          HostName srv.aspire.uowm.gr
          User mark
          IdentityFile ~/.ssh/id_aspire

        Host zafora pleiades.ece.uowm.gr
          HostName pleiades.ece.uowm.gr
          User ece01316
          IdentityFile ~/.ssh/id_zafora

        Host github.com
          HostName github.com
          User git
          IdentityFile ~/.ssh/id_gh_win
          IdentityFile ~/.ssh/id_ed25519

        Host *
          ServerAliveInterval 30
          ServerAliveCountMax 3
          TCPKeepAlive yes
          AddKeysToAgent yes
          SendEnv COLORTERM
      '';

      environment.shellAliases = {
        cat = "bat --paging=never";
        ls = "eza";
        ll = "eza -la";
        la = "eza -a";
        lt = "eza --tree";
        find = "fd";
        grep = "rg";
        du = "dust";
        df = "duf";
        ps = "procs";
        top = "btop";
        htop = "btop";
        watch = "viddy";
        dig = "doggo";
      };
    };
}
