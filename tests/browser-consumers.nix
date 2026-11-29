# SPDX-License-Identifier: MIT
{ pkgs, browserApp }:
let
  target =
    label: version: answer:
    let
      product = browserApp.packages."browser:${label}";
      inherit (product) projections;
    in
    {
      inherit answer version;
      producer = toString product;
      documentRoot = projections.web.documentRoot;
      resourceJar = projections.java-resources.classPath;
      maven = toString projections.maven;
      mavenCatalog = projections.maven.catalog;
    };
in
pkgs.runCommand "deno-browser-consumers"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.jdk21
    ];
    spec = builtins.toJSON {
      targets = [
        (target "greeting" "1.0.0" "hello, even 42")
        (target "next" "1.0.0" "hello, odd 43")
      ];
      chromium = if pkgs.stdenv.hostPlatform.isLinux then "${pkgs.chromium}/bin/chromium" else null;
    };
    passAsFile = [ "spec" ];
  }
  ''
    export HOME="$TMPDIR/home" NO_PROXY=127.0.0.1 no_proxy=127.0.0.1
    mkdir -p "$HOME"
    cp ${./browser/ResourceConsumer.java} ResourceConsumer.java
    python ${./browser/consume.py} "$specPath" "$out"
  ''
