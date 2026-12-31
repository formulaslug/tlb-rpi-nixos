{ stdenv, fetchFromGitHub, ... }:
let
  tag = "mm6108-2.3.0";
in stdenv.mkDerivation {
  pname = "morse-firmware";
  version = tag;

  src = fetchFromGitHub {
    owner = "MorseMicro";
    repo = "morse-firmware";
    inherit tag;
    hash = "sha256-laWeb8VC+hcwA4D7Bdupb3VlRNMD7NhhNbqjVj9onhk=";
  };

  # its just firmware binaries
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out"/lib/firmware/morse

    cp "$src"/firmware/*.bin "$out"/lib/firmware/morse
    cp "$src"/bcf/morsemicro/*.bin "$out"/lib/firmware/morse

    runHook postInstall
  '';
  
}
