# Zephyr build environment for the riscv CPU, loaded by direnv through
# ./.envrc (`use nix`).
#
# Toolchain: Zephyr SDK 1.0 from zephyr-nix (prebuilt, only downloaded and
# patched for NixOS, nothing is compiled). Its GCC is built with multilib, so
# libgcc exists for rv32i/ilp32: the CPU has no M/A/C, and a libgcc built for
# rv32gc (like nixpkgs' riscv32-embedded GCC) would put mul/div and compressed
# instructions into the image.
#
# nixpkgs is pinned to the revision zephyr-nix's own flake.lock uses: the
# system channel (nixos-26.05) lacks Python packages Zephyr's requirements
# name (spdx-python-model), and this one is the set zephyr-nix is tested with.
{ pkgs ? import
    (builtins.fetchTarball {
      url = "https://github.com/NixOS/nixpkgs/archive/2786a2a72088ecf32aea5b3ec52099e6a7cff78f.tar.gz";
      sha256 = "0fm3lxj743j3ksdhs31lb2sn9bkix3kvam2qb4hc8ipr2yzmbxbz";
    })
    { }
}:
let
  # Pinned, so the environment does not change on its own.
  # Update: new rev from github.com/nix-community/zephyr-nix, then
  #   nix-prefetch-url --unpack <archive url>  for the sha256.
  zephyr-nix-src = builtins.fetchTarball {
    url = "https://github.com/nix-community/zephyr-nix/archive/89c7227890bd616fbc7676c2e234188e55538b18.tar.gz";
    sha256 = "0y63pj8f9vrg2b7ccvj8g1r3rmgi4j4vfx064y3gvs2aja4mnpi1";
  };
  zephyr = pkgs.callPackage zephyr-nix-src { };
in
pkgs.mkShell {
  packages = [
    # One toolchain serves rv32 and rv64. Clang: add `withLlvm = true;` here
    # and set ZEPHYR_TOOLCHAIN_VARIANT below to "zephyr/llvm".
    (zephyr.sdk.override { targets = [ "riscv64-zephyr-elf" ]; })
    # west + the Python packages Zephyr's build needs; pyserial for the PC side
    # of the UART loader. One Python on PATH, so CMake finds all of them.
    (zephyr.pythonEnv.override { extraPackages = ps: [ ps.pyserial ]; })
    zephyr.hosttools-nix # dtc and other host tools, built from nixpkgs
    pkgs.cmake
    pkgs.ninja
  ];

  # The SDK's setup hook sets ZEPHYR_SDK_INSTALL_DIR.
  ZEPHYR_TOOLCHAIN_VARIANT = "zephyr";
}
