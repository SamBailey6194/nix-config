# rEFInd 0.14.2: the upstream release binaries (refind-bin), not a source build.
#
# nixpkgs removed pkgs.refind and boot.loader.refind as unmaintained (Dec 2026).
# The source build vendored from it used gnu-efi 4.0.2 with Arch's 0.14.2-2
# patches, and that binary crashed in ScanVolumes() before writing refind.log:
# rEFInd is compiled without GNU_EFI_USE_MS_ABI, so it calls gnu-efi 4's
# ms_abi ReallocatePool_1 with System V registers (rdi/rsi/rdx instead of
# rcx/rdx/r8). AddListElement reallocates the volume list at the 17th block
# device, and devtower-intel has about 20, so the screen went blank and the
# keyboard died the moment rEFInd started. Rod Smith's release binaries are
# built against gnu-efi 3, which has no such mismatch. Upstream has had no
# release since 0.14.2, so this stays pinned.
#
# Layout matches what modules/boot/refind expects:
#   share/refind/refind_x64.efi, share/refind/icons, share/refind/fonts
{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "refind-bin";
  version = "0.14.2";

  src = fetchurl {
    url = "mirror://sourceforge/project/refind/${finalAttrs.version}/refind-bin-${finalAttrs.version}.zip";
    hash = "sha256-QQx4KMT+wvIXm9lWBzUiQVgx0nwAQWOBuPcRU8GQoxE=";
  };

  nativeBuildInputs = [ unzip ];

  dontConfigure = true;
  dontBuild = true;
  # EFI binaries: nothing to strip or patch
  dontFixup = true;

  installPhase = ''
    runHook preInstall

    share=$out/share/refind
    install -d $share/drivers_x64 $share/tools_x64 $share/icons $share/fonts $share/docs

    install -m0644 refind/refind_x64.efi $share/refind_x64.efi
    install -m0644 refind/drivers_x64/*.efi $share/drivers_x64/
    install -m0644 refind/tools_x64/*.efi $share/tools_x64/
    install -m0644 refind/icons/*.png $share/icons/
    install -m0644 fonts/*.png $share/fonts/
    install -m0644 refind/refind.conf-sample $share/refind.conf-sample
    cp -r docs/. $share/docs/
    install -m0644 NEWS.txt README.txt CREDITS.txt COPYING.txt LICENSE.txt $share/docs/

    runHook postInstall
  '';

  meta = {
    description = "Graphical UEFI boot manager (upstream release binaries)";
    homepage = "https://www.rodsbooks.com/refind/";
    license = lib.licenses.gpl3Plus;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
  };
})
