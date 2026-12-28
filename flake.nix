{
  description = "Lenovo Legion Linux frontend and development tools";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      # SDK and tool dependency hashes come from the official stable release.
      flutterSdk = pkgs.flutterPackages.mkFlutter (
        builtins.fromJSON (builtins.readFile ./packaging/nix/flutter.json)
        // {
          # Adapt Nixpkgs' SDK tool patches to Flutter 3.50's moved methods.
          patches =
            builtins.filter (
              patch:
              !(builtins.elem (builtins.baseNameOf patch) [
                "disable-auto-update.patch"
                "override-host-platform-base.patch"
              ])
            ) pkgs.flutter.unwrapped.patches
            ++ [
              ./packaging/nix/flutter-tools.patch
            ];
        }
      );
      flutter = (pkgs.flutterPackages.wrapFlutter flutterSdk).override {
        supportedTargetFlutterPlatforms = [
          "universal"
          "linux"
        ];
        extraPkgConfigPackages = [ pkgs.libthai ];
      };
      frontend = pkgs.callPackage ./packaging/nix/frontend.nix { inherit flutterSdk flutter; };
      staticHelper = pkgs.pkgsStatic.callPackage ./packaging/nix/static-helper.nix { };
      appimage = pkgs.callPackage ./packaging/nix/appimage.nix { inherit frontend staticHelper; };
      frontendSource = pkgs.callPackage ./packaging/nix/sources.nix { inherit frontend; };
      tag = pkgs.writeShellApplication {
        name = "legion-tag";
        runtimeInputs = with pkgs; [
          bash
          coreutils
          git
          gnused
          jq
          yq-go
          openssh
          gnupg
        ];
        text = builtins.readFile ./tool/packaging/tag.sh;
      };
    in
    {
      packages.${system} = {
        default = frontend;
        inherit frontend appimage;
        frontend-source = frontendSource;
      };
      nixosModules.default =
        { pkgs, ... }:
        let
          sleepHook = pkgs.writeShellScript "legion-graphics-sleep" ''
            set -eu
            sleep_mode_action="''${SYSTEMD_SLEEP_ACTION:-''${2:-}}"
            if [ -n "''${SYSTEMD_SLEEP_ACTION:-}" ]; then
              case "$SYSTEMD_SLEEP_ACTION" in
                hibernate|hybrid-sleep) ;;
                *) exit 0 ;;
              esac
            else
              case "''${2:-}" in
                hibernate|hybrid-sleep|suspend-then-hibernate) ;;
                *) exit 0 ;;
              esac
            fi
            if [ -n "''${LEGION_IGPUMODE_PATH:-}" ]; then
              igpumode_path="$LEGION_IGPUMODE_PATH"
            elif [ -e /sys/module/legion_laptop/drivers/platform:legion/legion/igpumode ]; then
              igpumode_path=/sys/module/legion_laptop/drivers/platform:legion/legion/igpumode
            else
              igpumode_path=/sys/module/legion_laptop/drivers/platform:legion/PNP0C09:00/igpumode
            fi
            [ -e "$igpumode_path" ] || exit 0
            export PATH="''${LEGION_SLEEP_PATH:-${pkgs.lsof}/bin:${pkgs.kbd}/bin:${pkgs.systemd}/bin:/run/current-system/sw/bin:${pkgs.coreutils}/bin}"
            pci_devices_dir="''${LEGION_PCI_DEVICES_DIR:-/sys/bus/pci/devices}"
            power_disk_path="''${LEGION_POWER_DISK_PATH:-/sys/power/disk}"
            tty_active="''${LEGION_TTY_ACTIVE:-/sys/class/tty/tty0/active}"
            state_file="''${LEGION_SLEEP_VT_STATE:-/run/legion-graphics-pre-sleep-vt}"

            has_nvidia_gpu() {
              [ -d "$pci_devices_dir" ] || return 1
              for dev in "$pci_devices_dir"/*; do
                [ -r "$dev/vendor" ] && [ -r "$dev/class" ] || continue
                vendor=""
                dev_class=""
                IFS= read -r vendor < "$dev/vendor" || [ -n "$vendor" ] || continue
                IFS= read -r dev_class < "$dev/class" || [ -n "$dev_class" ] || continue
                case "$vendor:$dev_class" in
                  0x10de:0x03*) return 0 ;;
                esac
              done
              return 1
            }

            select_detached_hibernate_mode() {
              [ "$sleep_mode_action" != "hybrid-sleep" ] || return 0
              [ -r "$igpumode_path" ] && [ -w "$power_disk_path" ] || return 0
              igpu_mode=""
              IFS= read -r igpu_mode < "$igpumode_path" || [ -n "$igpu_mode" ] || return 0
              [ "$igpu_mode" = "1" ] || return 0
              if has_nvidia_gpu; then
                return 0
              fi
              printf 'shutdown\n' > "$power_disk_path" 2>/dev/null || true
            }

            read_active_vt() {
              [ -r "$tty_active" ] || return 1
              active_tty=""
              IFS= read -r active_tty < "$tty_active" || [ -n "$active_tty" ] || return 1
              case "$active_tty" in
                tty[0-9]*) vt="''${active_tty#tty}" ;;
                *) return 1 ;;
              esac
              case "$vt" in
                ""|*[!0-9]*|0) return 1 ;;
              esac
              printf '%s\n' "$vt"
            }

            restore_vt() {
              [ -r "$state_file" ] || return 0
              saved_vt=""
              IFS= read -r saved_vt < "$state_file" || [ -n "$saved_vt" ] || true
              rm -f "$state_file"
              case "$saved_vt" in
                ""|*[!0-9]*|0) return 0 ;;
              esac
              cur_vt="$(read_active_vt || true)"
              if [ -n "$cur_vt" ] && [ "$cur_vt" = "$saved_vt" ]; then
                return 0
              fi
              if command -v chvt >/dev/null 2>&1 && ${pkgs.coreutils}/bin/timeout 5s chvt "$saved_vt" >/dev/null 2>&1; then
                return 0
              fi
              if command -v busctl >/dev/null 2>&1; then
                ${pkgs.coreutils}/bin/timeout 5s busctl call org.freedesktop.login1 /org/freedesktop/login1/seat/seat0 org.freedesktop.login1.Seat SwitchTo u "$saved_vt" >/dev/null 2>&1 || true
              fi
            }

            case "''${1:-}" in
              pre)
                select_detached_hibernate_mode
                rm -f "$state_file"
                if vt="$(read_active_vt)"; then
                  printf '%s\n' "$vt" > "$state_file"
                fi
                exit 0
                ;;
              post)
                ;;
              *)
                exit 0
                ;;
            esac

            status=0
            helper="''${LEGION_GRAPHICS_HELPER:-${frontend}/app/legion-linux-frontend/libexec/legion-control-helper}"
            if [ -x "$helper" ]; then
              LEGION_GRAPHICS_APPLY_TRIGGER=resume ${pkgs.coreutils}/bin/timeout --kill-after=5s 90s \
                "$helper" --graphics-apply || status=$?
            fi

            restore_vt
            exit "$status"
          '';
        in
        {
          environment.systemPackages = [
            frontend
            pkgs.lsof
          ];
          environment.etc."systemd/system-sleep/legion-graphics" = {
            source = sleepHook;
            mode = "0755";
          };
          systemd.services.legion-graphics = {
            description = "Apply Lenovo iGPU-only graphics before sign-in";
            after = [
              "systemd-modules-load.service"
              "systemd-udev-trigger.service"
            ];
            before = [ "display-manager.service" ];
            wantedBy = [ "display-manager.service" ];
            path = [ pkgs.lsof ];
            restartIfChanged = false;
            unitConfig.ConditionPathExists = [
              "|/sys/module/legion_laptop/drivers/platform:legion/legion/igpumode"
              "|/sys/module/legion_laptop/drivers/platform:legion/PNP0C09:00/igpumode"
            ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              Environment = "LEGION_GRAPHICS_APPLY_TRIGGER=boot";
              ExecStart = "${frontend}/app/legion-linux-frontend/libexec/legion-control-helper --graphics-apply";
              TimeoutStartSec = "90s";
            };
          };
        };
      apps.${system} = {
        default = {
          type = "app";
          program = pkgs.lib.getExe frontend;
        };
        frontend = {
          type = "app";
          program = pkgs.lib.getExe frontend;
        };
        tag = {
          type = "app";
          program = pkgs.lib.getExe tag;
        };
      };
      checks.${system} = {
        release-tag =
          pkgs.runCommand "legion-tag-test"
            {
              nativeBuildInputs = with pkgs; [
                git
                openssh
                yq-go
                jq
              ];
            }
            ''
              bash ${./test/tool/tag_test.sh} ${./tool/packaging/update_nix_metadata.sh} ${pkgs.lib.getExe tag}
              touch "$out"
            '';
        frontend-package = import ./control/test/frontend_package.nix { inherit pkgs frontend; };
        nix-metadata =
          pkgs.runCommand "legion-nix-metadata"
            {
              nativeBuildInputs = [
                pkgs.yq-go
                pkgs.jq
                pkgs.diffutils
              ];
            }
            ''
              yq -o=json '.' ${./pubspec.yaml} | jq -S . > pubspec.json
              yq -o=json '.' ${./pubspec.lock} | jq -S . > pubspec.lock.json
              diff -u ${./packaging/nix/pubspec.json} pubspec.json
              diff -u ${./packaging/nix/pubspec.lock.json} pubspec.lock.json
              touch "$out"
            '';
        helper-bootstrap = import ./control/test/helper_bootstrap.nix {
          inherit pkgs;
        };
        appimage-package =
          pkgs.runCommand "legion-appimage-check"
            {
              nativeBuildInputs = [ pkgs.patchelf ];
            }
            ''
              ${appimage} --appimage-extract >/dev/null
              test -x squashfs-root/AppRun
              test -x squashfs-root/usr/lib/legion_frontend/legion_frontend
              test -f squashfs-root/usr/share/glib-2.0/schemas/gschemas.compiled
              status=0
              while IFS= read -r -d "" file; do
                rpath="$(patchelf --print-rpath "$file" 2>/dev/null)" || continue
                case "$rpath" in
                  *nix/store*)
                    echo "The AppImage keeps a Nix store library path: $file" >&2
                    status=1
                    ;;
                esac
              done < <(find squashfs-root -type f -print0)
              [ "$status" = 0 ]
              touch "$out"
            '';
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          flutter
          clang
          cmake
          ninja
          pkg-config
          # Release fixtures inspect Debian and AppImage payloads.
          dpkg
          squashfsTools
          git
          openssh
          nix.out
          gtk3
          wayland
          wayland-scanner
          wayland-protocols
          glib
          libthai
          fribidi
          gsettings-desktop-schemas
          jdk17
          dbus
          xvfb-run
          yq-go
          jq
        ];

        # JNI build hooks compile against this JDK and load its JVM at runtime.
        JAVA_HOME = "${pkgs.jdk17}";
        # Direct Dart commands need the Flutter root in Nix's split SDK layout.
        FLUTTER_ROOT = "${flutter}";
        LD_LIBRARY_PATH = "${pkgs.jdk17}/lib/server";
        # handy_window's bundled libhandy includes fribidi headers directly.
        NIX_CFLAGS_COMPILE = "-I${pkgs.lib.getDev pkgs.fribidi}/include/fribidi";
        GSETTINGS_SCHEMA_DIR = "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}/glib-2.0/schemas";
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
