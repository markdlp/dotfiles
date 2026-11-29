{ ... }:

{
  flake.modules.nixos.core-base =
    {
      config,
      pkgs,
      options,
      lib,
      ...
    }:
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

        # Secrets management & credentials
        bitwarden-cli
        secretspec

        # Terminal capabilities (ensures xterm-kitty works over SSH on headless hosts)
        kitty.terminfo
      ];

      # --- SSH CLIENT HARDENING ---
      programs.ssh.extraConfig = lib.mkAfter ''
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
