{ config, pkgs, lib, ... }:

{
  # ── KDE Plasma 6 on Wayland, SDDM login ─────────────────────────────────────
  # Wayland is the default session; SDDM itself runs on Wayland too. On NVIDIA
  # this pairs with modesetting.enable = true (set in nvidia.nix), which is
  # required for a working Wayland session.
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };
  services.desktopManager.plasma6.enable = true;

  # ── kde-gtk-config: unload fix for its GTK3 modules (KDE bug 530350) ────────
  # GTK unloads colorreload-gtk-module when XSettings change, but released
  # versions leave its colors.css monitor connected, so the next theme switch
  # calls into unmapped code and segfaults any GTK3 app (Vivaldi). Upstream
  # ea7662b0, master only; drop once a release carries it.
  nixpkgs.overlays = [
    (final: prev: {
      kdePackages = prev.kdePackages.overrideScope (_kfinal: kprev: {
        kde-gtk-config = kprev.kde-gtk-config.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [
            (final.fetchpatch {
              url = "https://invent.kde.org/plasma/kde-gtk-config/-/commit/ea7662b0152b9168410067ceb91d91af7c70397a.patch";
              hash = "sha256-U97ujvp40z6xlIZClpdA7LuHrk+RrQcgi1IN9jdSBgM=";
            })
          ];
        });
      });
    })
  ];

  # Pre-selects Niri in SDDM's session chooser — "niri" is nixpkgs' niri
  # package's declared passthru.providedSessions value (see
  # desktop-niri.nix), the only valid value for this option since it's
  # checked directly against every session package's providedSessions list.
  # Niri is the daily driver; Plasma/Dragonized/COSMIC stay selectable from
  # the picker.
  services.displayManager.defaultSession = "niri";

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
}
