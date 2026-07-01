{
  description = "Example Swift project built with swiftix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    swiftix.url = "github:stillwind-ai/swiftix";
  };

  outputs = { self, nixpkgs, swiftix, ... }:
    let
      systems = [ "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems f;
    in {
      packages = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          swiftixPkgs = swiftix.packages.${system};
          mkSwiftPackage = swiftix.lib.mkSwiftPackage { inherit pkgs; };
          swiftpm2nixHelpers = swiftix.lib.swiftpm2nixHelpers { inherit pkgs; };

          version = "0.1.0";
          bundleId = "com.thattomperson.MediaKey";

          swift = swiftix.packages.${system}.swift-6_3;
          sdkRoot = "${pkgs.apple-sdk_26}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk";
        in rec {
          swiftpm2nix = swiftixPkgs.swiftpm2nix;

          # Render AppIcon.icns reproducibly: ImageRenderer draws each size from
          # Tools/GenerateIcon.swift, then png2icns packs them (no Apple iconutil,
          # which isn't in nixpkgs). Wired into `app` below.
          icon = pkgs.runCommand "AppIcon.icns" {
            nativeBuildInputs = [ swift pkgs.apple-sdk_26 pkgs.libicns ];
          } ''
            export SDKROOT="${sdkRoot}"
            export HOME="$(mktemp -d)"
            mkdir -p pngs
            for s in 16 32 128 256 512 1024; do
              swift ${./Tools/GenerateIcon.swift} "$s" "pngs/icon-$s.png"
            done
            mkdir -p $out
            png2icns $out/AppIcon.icns pngs/*.png
          '';

          default = mkSwiftPackage {
            pname = "mediakey";
            inherit version;
            src = ./.;
            swift = swiftix.packages.${system}.swift-6_3;
            swiftpmGenerated = swiftpm2nixHelpers ./nix;
            executableName = "MediaKey";

            buildInputs = [
              pkgs.libiconv
            ];

            appleSdk = pkgs.apple-sdk_26;
          };

          # Assemble a macOS .app bundle from the plain executable + resources.
          #
          # LSUIElement=true keeps it a menu-bar-only (accessory) app. The
          # com.apple.security.automation.apple-events entitlement plus
          # NSAppleEventsUsageDescription are required so the app can send Apple
          # Events (via ScriptingBridge) to control Music and Spotify.
          app = pkgs.runCommand "MediaKey.app" { } ''
            app=$out/Applications/MediaKey.app
            mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

            cp ${default}/bin/MediaKey "$app/Contents/MacOS/MediaKey"
            chmod +w "$app/Contents/MacOS/MediaKey"

            # App icon — built reproducibly by the `icon` derivation.
            cp ${icon}/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

            cat > "$app/Contents/Info.plist" <<PLIST
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
              <key>CFBundleExecutable</key><string>MediaKey</string>
              <key>CFBundleIdentifier</key><string>${bundleId}</string>
              <key>CFBundleName</key><string>MediaKey</string>
              <key>CFBundleDisplayName</key><string>MediaKey</string>
              <key>CFBundleShortVersionString</key><string>${version}</string>
              <key>CFBundleVersion</key><string>${version}</string>
              <key>CFBundlePackageType</key><string>APPL</string>
              <key>CFBundleIconFile</key><string>AppIcon</string>
              <key>LSMinimumSystemVersion</key><string>26.0</string>
              <key>LSUIElement</key><true/>
              <key>NSAppleEventsUsageDescription</key><string>MediaKey controls Apple Music and Spotify (play, pause, next, previous) in response to your keyboard's media keys.</string>
            </dict></plist>
            PLIST

            cat > "$app/Contents/MediaKey.entitlements" <<PLIST
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
              <key>com.apple.security.automation.apple-events</key><true/>
            </dict></plist>
            PLIST

            # Note: the .app is left UNSIGNED. Codesigning needs Apple's
            # codesign_allocate, which isn't available in the nix sandbox, so sign
            # (with the entitlements above) outside the build after copying it out
            # of the store, e.g.:
            #   cp -R result/Applications/MediaKey.app /Applications/
            #   chmod -R u+w /Applications/MediaKey.app
            #   codesign --force --deep --sign - \
            #     --entitlements /Applications/MediaKey.app/Contents/MediaKey.entitlements \
            #     /Applications/MediaKey.app
            # Ad-hoc signing is enough to run locally.
          '';
        }
      );

      devShells = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          isDarwin = pkgs.lib.hasSuffix "darwin" system;
          swift = swiftix.packages.${system}.swift-6_3;
        in {
          default = pkgs.mkShell {
            packages = [ swift ]
              ++ pkgs.lib.optionals isDarwin [ pkgs.apple-sdk_26 ]
              ++ pkgs.lib.optionals (!isDarwin) [ pkgs.stdenv.cc ];

            shellHook = pkgs.lib.optionalString isDarwin ''
              export SDKROOT="${pkgs.apple-sdk_26}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
            '' + pkgs.lib.optionalString (!isDarwin) ''
              export C_INCLUDE_PATH="${pkgs.stdenv.cc.libc.dev}/include"
              export LIBRARY_PATH="${pkgs.stdenv.cc.libc}/lib:${pkgs.stdenv.cc.cc.lib}/lib"
            '';
          };
        }
      );
    };
}
