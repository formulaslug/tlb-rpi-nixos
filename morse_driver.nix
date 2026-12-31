# morse_driver kernel driver
{ fetchFromGitHub, stdenv, kernel, kmod, kernelModuleMakeFlags, ... }:
let
  tag = "mm6108-2.3.0";
in
stdenv.mkDerivation {
  pname = "morse_driver";
  version = "${tag}-${kernel.version}";

  src = fetchFromGitHub {
    owner = "MorseMicro";
    repo = "morse_driver";
    tag = "mm6108-2.3.0";
    hash = "sha256-qP/Kmgj6ONKC+wmHwnsg0oCYeDKIA4CmHIYjQY0pSPw=";
    fetchSubmodules = true;
  };

  enableParallelBuilding = true;

  nativeBuildInputs = [ kmod ] ++ kernel.moduleBuildDependencies;

  # See the Makefile for which variables need to be overridden. 
  # Reference: https://wiki.nixos.org/wiki/Linux_kernel#Packaging_out-of-tree_kernel_modules
  makeFlags = kernelModuleMakeFlags ++ [
    "KERNEL_SRC=${kernel.dev}/lib/modules/${kernel.modDirVersion}/build"
    "INSTALL_MOD_PATH=$(out)"

    # https://github.com/MorseMicro/morse_driver/blob/mm8108-2.3.1/Kconfig
    "CONFIG_WLAN_VENDOR_MORSE=m"
    "CONFIG_MORSE_SDIO=n"
    "CONFIG_MORSE_USB=n"
    "CONFIG_MORSE_SPI=y"
    "CONFIG_MORSE_USER_ACCESS=y"
    "CONFIG_MORSE_COUNTRY=US"
    "CONFIG_MORSE_POWERSAVE_MODE=0"
    "CONFIG_MORSE_DHCP_OFFLOAD=n"
    "CONFIG_MORSE_ARP_OFFLOAD=n"
    "CONFIG_MORSE_REATTACH_HW=n" # maybe y?
    "CONFIG_MORSE_KUNIT_TEST=n"
    "CONFIG_MORSE_VENDOR_COMMAND=y"

    "DEBUG=n"
  ];

  buildTargets = [ "modules" ];
  installTargets = [ "modules_install" ];

  meta = {
    description = "Morse Micro's fully-featured Linux driver.";
    homepage = "https://github.com/MorseMicro/morse_driver";
  };
}

