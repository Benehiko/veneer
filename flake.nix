{
  description = "veneer: a Linux-native game launcher for Proton, Wine, gamescope and OptiScaler";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      depsHash = "sha256-srIsJT0GiTdHKbU0E/vwdAk3ETGj7L66mFI/PShebcw=";
      version = "0.0.0-${self.shortRev or self.dirtyShortRev or "unknown"}";
    in
    {
      packages = forAll (
        pkgs:
        let
          zig = pkgs.zig_0_17;
          src = pkgs.lib.cleanSource ./.;

          deps = pkgs.stdenvNoCC.mkDerivation {
            name = "veneer-zig-deps";
            inherit src;
            nativeBuildInputs = [ zig ];
            dontConfigure = true;
            dontInstall = true;
            dontFixup = true;
            buildPhase = ''
              export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-cache
              zig build --pkg-dir $out -Doptimize=safe --help > /dev/null
            '';
            outputHashMode = "recursive";
            outputHashAlgo = "sha256";
            outputHash = depsHash;
          };

          runtimeLibs = map pkgs.lib.getLib [
            pkgs.vulkan-loader
            pkgs.libglvnd
            pkgs.libdrm
            pkgs.dbus
            pkgs.systemdLibs
            pkgs.pipewire
            pkgs.libpulseaudio
            pkgs.alsa-lib
            pkgs.libxtst
            pkgs.fribidi
            pkgs.libthai
            pkgs.libusb1
            pkgs.liburing
            pkgs.wayland
            pkgs.libxkbcommon
            pkgs.libdecor
            pkgs.libx11
            pkgs.libxcursor
            pkgs.libxext
            pkgs.libxfixes
            pkgs.libxi
            pkgs.libxrandr
            pkgs.libxscrnsaver
          ];
        in
        {
          inherit deps;
          default = pkgs.stdenv.mkDerivation {
            pname = "veneer";
            inherit version src;
            nativeBuildInputs = [
              zig
              pkgs.autoPatchelfHook
            ];
            buildInputs = runtimeLibs;
            runtimeDependencies = runtimeLibs;
            autoPatchelfIgnoreMissingDeps = [
              "libsteam_api.so"
              "libsndio.so.7"
              "libjack.so.0"
              "libGLES_CM.so.1"
              "libGLESv1_CM.so.1"
            ];
            dontConfigure = true;
            dontBuild = true;
            dontAutoPatchelf = true;
            postFixup = ''
              autoPatchelf $out/bin
            '';
            installPhase = ''
              runHook preInstall
              export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-cache
              cp -r ${deps} $TMPDIR/zig-pkg
              chmod -R u+w $TMPDIR/zig-pkg
              zig build --pkg-dir $TMPDIR/zig-pkg -Doptimize=safe -Dversion=${version} -Ddesktop-exec=$out/bin/veneer --prefix $out
              runHook postInstall
            '';
            meta = {
              description = "Linux-native game launcher for Proton, Wine, gamescope and OptiScaler";
              license = pkgs.lib.licenses.gpl3Plus;
              platforms = systems;
              mainProgram = "veneer";
            };
          };
        }
      );

      devShells = forAll (
        pkgs:
        pkgs.lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
          translators =
            let
              win32Cc =
                cross:
                cross.stdenv.cc.override (old: {
                  cc = old.cc.override {
                    threadsCross = {
                      model = "win32";
                      package = null;
                    };
                  };
                });
              cc64 = win32Cc pkgs.pkgsCross.mingwW64;
              cc32 = win32Cc pkgs.pkgsCross.mingw32;
              pthreads64 = pkgs.pkgsCross.mingwW64.windows.pthreads;
              pthreads32 = pkgs.pkgsCross.mingw32.windows.pthreads;
            in
            pkgs.mkShellNoCC {
              packages = [
                pkgs.bash
                pkgs.git
                pkgs.gawk
                pkgs.meson
                pkgs.python3
                pkgs.ninja
                pkgs.glslang
                pkgs.zstd
                pkgs.wine64
                cc64
                cc64.bintools
                cc32
                cc32.bintools
              ];
              NIX_CFLAGS_COMPILE_x86_64_w64_mingw32 = "-I${pthreads64}/include";
              NIX_LDFLAGS_x86_64_w64_mingw32 = "-L${pthreads64}/lib";
              NIX_CFLAGS_COMPILE_i686_w64_mingw32 = "-I${pthreads32}/include";
              NIX_LDFLAGS_i686_w64_mingw32 = "-L${pthreads32}/lib";
            };
        }
        // {
          default = pkgs.mkShellNoCC {
            packages = [
              pkgs.zig_0_17
              pkgs.gnumake
              pkgs.git
              pkgs.libarchive
              pkgs.llvm
              pkgs.cosign
              pkgs.nfpm
              pkgs.gh
              pkgs.pandoc
              pkgs.pagefind
              pkgs.librsvg
            ];
          };
        }
      );

      formatter = forAll (pkgs: pkgs.nixfmt);
    };
}
