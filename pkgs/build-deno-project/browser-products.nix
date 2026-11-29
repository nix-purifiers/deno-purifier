# SPDX-License-Identifier: MIT
{
  lib,
  stdenv,
  runCommand,
  python3,
  purifier,
  common,
  buildCommands,
  browserProducts,
  denoPackage,
  fetchurl,
}:
let
  # Deno 2.9.8 downloads this exact helper before it bundles a project.
  # Match the upstream esbuild.rs version, cache epoch and platform mapping.
  esbuildVersion = "0.25.5";
  sdkHelpers = {
    x86_64-linux = {
      target = "linux-x64";
      hash = "sha256-lako2Bh8b3rWMqPzu/AfZt/Vta23JLi/7sX/9z/y2Ro=";
    };
    aarch64-linux = {
      target = "linux-arm64";
      hash = "sha256-rlpYATCvGnx7h2BGbJroWiV4LmMzC4woVcwV7QB90w0=";
    };
    aarch64-darwin = {
      target = "darwin-arm64";
      hash = "sha256-YaMSvLgknQWGOcQFz2N43TEH3lU1qZdJc8SKbdDS0GI=";
    };
  };
  sdkHelper =
    sdkHelpers.${stdenv.buildPlatform.system}
      or (throw "deno-purifier: browser bundler helper is unavailable on this build platform.");
  inherit (sdkHelper) target;
  helper = fetchurl {
    url = "https://registry.npmjs.org/@esbuild/${target}/-/${target}-${esbuildVersion}.tgz";
    inherit (sdkHelper) hash;
  };
  coordinate =
    value: builtins.isString value && builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" value != null;
  relativePath =
    value:
    builtins.isString value
    && builtins.match "[A-Za-z0-9._/-]+" value != null
    && lib.all (
      part:
      !builtins.elem part [
        ""
        "."
        ".."
      ]
    ) (lib.splitString "/" value);
  validWebjar =
    webjar:
    builtins.isAttrs webjar
    &&
      removeAttrs webjar [
        "groupId"
        "artifactId"
        "version"
      ] == { }
    && coordinate (webjar.groupId or "org.webjars.deno")
    && coordinate (webjar.artifactId or null)
    && coordinate (webjar.version or null);
  validProduct =
    name: spec:
    coordinate name
    && builtins.isAttrs spec
    &&
      removeAttrs spec [
        "entrypoint"
        "assets"
        "webjar"
      ] == { }
    && relativePath (spec.entrypoint or null)
    && builtins.match ".*\\.(js|mjs|jsx|ts|mts|tsx)" spec.entrypoint != null
    && builtins.isList (spec.assets or [ ])
    && lib.all relativePath (spec.assets or [ ])
    && lib.unique (spec.assets or [ ]) == (spec.assets or [ ])
    && !(builtins.elem "main.js" (spec.assets or [ ]))
    && (!(spec ? webjar) || validWebjar spec.webjar);
in
assert
  builtins.isAttrs browserProducts
  && lib.all (name: validProduct name browserProducts.${name}) (builtins.attrNames browserProducts)
  || throw "deno-purifier: browserProducts requires owned JS/TS entry points, distinct assets and optional WebJar coordinates.";
assert
  browserProducts == { }
  || (denoPackage.version or "") == "2.9.8"
  || throw "deno-purifier: browserProducts currently has an offline bundler helper for Deno 2.9.8.";
lib.mapAttrs (
  name: spec:
  let
    producer = stdenv.mkDerivation (
      common
      // {
        pname = "deno-browser-${name}";
        version = "1";
        dontInstall = true;
        buildPhase = ''
          runHook preBuild
          ${buildCommands}
          helperDir="$DENO_DIR/dl/esbuild-${esbuildVersion}-1"
          mkdir -p "$helperDir"
          tar -xzOf ${helper} package/bin/esbuild > "$helperDir/esbuild-${target}"
          chmod +x "$helperDir/esbuild-${target}"
          test "$("$helperDir/esbuild-${target}" --version)" = ${esbuildVersion}
          root=$(pwd -P)
          ownedFile() {
            local resolved
            resolved=$(realpath -e -- "$1")
            case "$resolved" in
              "$root"/*) test -f "$resolved" && printf '%s\n' "$resolved" && return ;;
            esac
            echo "deno-purifier: browser input is not an owned file: $1" >&2
            return 1
          }
          entry=$(ownedFile ${lib.escapeShellArg spec.entrypoint})
          mkdir -p "$out"
          deno bundle --lock=deno.lock --frozen-lockfile --platform=browser --format=esm \
            --packages=bundle --output="$out/main.js" "$entry"
          test -s "$out/main.js"
          for asset in ${lib.escapeShellArgs (spec.assets or [ ])}; do
            file=$(ownedFile "$asset")
            if [ -e "$out/$asset" ] || [ -L "$out/$asset" ]; then
              echo "deno-purifier: browser asset collides with a bundle output: $asset" >&2
              exit 1
            fi
            install -D -m644 "$file" "$out/$asset"
          done
          runHook postBuild
        '';
      }
    );
    projections =
      purifier.resourceProjections {
        inherit producer runCommand python3;
        roots."." = ".";
      }
      // lib.optionalAttrs (spec ? webjar) (
        purifier.webjarProjections (
          {
            groupId = "org.webjars.deno";
            inherit producer runCommand python3;
            assets = producer;
          }
          // spec.webjar
        )
      );
  in
  producer // { inherit projections; }
) browserProducts
