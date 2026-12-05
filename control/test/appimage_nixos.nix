{
  pkgs,
  image,
  frontend ? null,
}:
let
  fixtures = pkgs.callPackage ./fixtures.nix { };
  probe = pkgs.callPackage ./bootstrap-package.nix { inherit fixtures; };
in
pkgs.testers.runNixOSTest {
  name = "legion-appimage-nixos";
  nodes.machine = {
    security.polkit.enable = true;
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id != "org.freedesktop.systemd1.manage-units") return;
        if (subject.user == "approved") {
          try {
            if (polkit.spawn(["${pkgs.coreutils}/bin/cat", "/run/legion-gui-approval"]).trim() == "deny")
              return polkit.Result.NO;
          } catch (e) {}
          return polkit.Result.YES;
        }
        if (subject.user == "denied") return polkit.Result.NO;
        if (subject.user == "challenge") return polkit.Result.AUTH_ADMIN;
      });
    '';
    users.users.approved = {
      isNormalUser = true;
      uid = 1000;
    };
    users.users.denied = {
      isNormalUser = true;
      uid = 1001;
    };
    users.users.challenge = {
      isNormalUser = true;
      uid = 1002;
    };
    programs.appimage.enable = true;
    environment.etc."legion-control-lifecycle-test-vm".text =
      "legion-control-disposable-lifecycle-vm\n";
    environment.etc."legion-vm-tests".source = ./.;
    environment.systemPackages = [
      probe
      fixtures
      pkgs.util-linux
      pkgs.xvfb-run
      pkgs.xdotool
      pkgs.xorg.xprop
      pkgs.sway
      pkgs.grim
      pkgs.jq
      pkgs.imagemagick
      (pkgs.tesseract.override { enableLanguages = [ "eng" ]; })
    ]
    ++ pkgs.lib.optional (frontend != null) frontend;
    systemd.services.legion-bootstrap-gate.serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "legion-bootstrap-test-gate" ''
        trap 'exit 0' USR1
        ${pkgs.coreutils}/bin/sleep 30 &
        wait
      '';
      TimeoutStartSec = 35;
    };
    hardware.graphics.enable = true;
    virtualisation.memorySize = 3072;
    virtualisation.cores = 2;
  };
  # Keep only the upstream driver's command and evidence-transfer bridge here.
  testScript = ''
    start_all()
    try:
        machine.succeed("bash /etc/legion-vm-tests/helper_bootstrap.sh ${probe} ${fixtures}", timeout=900)
        ${pkgs.lib.optionalString (frontend != null) ''
        machine.succeed("bash /etc/legion-vm-tests/frontend_package.sh ${frontend}", timeout=420)
        ''}
        machine.succeed("bash /etc/legion-vm-tests/appimage_nixos.sh ${image} ${fixtures}", timeout=900)
    finally:
        for path in [
            "/home/approved/gui.log",
            "/home/approved/wayland.log",
            "/home/approved/wayland-launcher.log",
            "/home/approved/sway.log",
            "/home/approved/wayland-diagnostics",
            "/home/approved/gui-evidence",
        ]:
            if machine.execute(f"test -e {path}")[0] == 0:
                machine.copy_from_machine(path)
  '';
}
