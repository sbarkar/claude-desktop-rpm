# Repackages Anthropic's official claude-desktop .deb as an openSUSE RPM.
# The payload is byte-identical to the .deb: no stripping, no patching.
# Built by scripts/build-rpm.sh; see https://github.com/sbarkar/claude-desktop-rpm

%global debug_package %{nil}
%global __os_install_post %{nil}
%global __brp_strip %{nil}
%define _build_id_links none
# Bundled Chromium/Electron libraries are private to the app.
%global __provides_exclude_from ^/usr/lib/claude-desktop/.*$
%global __requires_exclude ^(libffmpeg\\.so|libvulkan\\.so\\.1|libvk_swiftshader\\.so|libnode\\.so).*$

Name:           claude-desktop
Version:        %{upstream_version}
Release:        3
Summary:        Claude desktop app (official Anthropic build, repackaged)
License:        SUSE-NonFree
URL:            https://claude.ai/download
ExclusiveArch:  x86_64
AutoReqProv:    yes

Requires:       xdg-utils
Requires:       xdg-desktop-portal
Requires:       (xdg-desktop-portal-kde6 or xdg-desktop-portal-gtk or xdg-desktop-portal-gnome)
Requires:       (kde-cli-tools6 or glib2-tools or trash-cli or gvfs)
Recommends:     libayatana-appindicator3-1
Recommends:     bubblewrap
Recommends:     socat
Recommends:     openssh-clients
Recommends:     qemu-x86
Requires:       qemu-ovmf-x86_64
Recommends:     virtiofsd
Recommends:     ca-certificates

# Replace the community repackaging; both use ~/.config/Claude.
Obsoletes:      claude-desktop-unofficial < 9999

%description
Anthropic's official Claude Desktop for Linux, taken unmodified from
Anthropic's signed apt repository and repackaged as an RPM.
Not built or supported by Anthropic.

%prep
%build

%install
cp -a %{payload}/usr %{buildroot}/
rm -rf %{buildroot}/usr/share/lintian
res=/usr/lib/claude-desktop/resources
# What Anthropic's postinst copies into place, shipped as owned files instead.
install -Dm0644 %{buildroot}$res/gnome-search-provider/com.anthropic.Claude.search-provider.ini \
  %{buildroot}/usr/share/gnome-shell/search-providers/com.anthropic.Claude.search-provider.ini
install -Dm0644 %{buildroot}$res/gnome-search-provider/com.anthropic.Claude.SearchProvider.service \
  %{buildroot}/usr/share/dbus-1/services/com.anthropic.Claude.SearchProvider.service
install -Dm0644 %{buildroot}$res/linux-mime/com.anthropic.Claude.xml \
  %{buildroot}/usr/share/mime/packages/com.anthropic.Claude.xml
: > %{_builddir}/extra-files
# Cowork looks for UEFI firmware only at Debian's /usr/share/OVMF paths and
# derives the VARS path from the CODE path. Point them at openSUSE's
# qemu-ovmf-x86_64 4M images. (Replaces the unowned links the community
# package created and deletes on removal.)
mkdir -p %{buildroot}/usr/share/OVMF
ln -s ../qemu/ovmf-x86_64-4m-code.bin %{buildroot}/usr/share/OVMF/OVMF_CODE.fd
ln -s ../qemu/ovmf-x86_64-4m-vars.bin %{buildroot}/usr/share/OVMF/OVMF_VARS.fd
# Everything in the app dir except chrome-sandbox, which is listed separately with its setuid bit.
for e in %{buildroot}/usr/lib/claude-desktop/*; do
  [ "${e##*/}" = chrome-sandbox ] || echo "/usr/lib/claude-desktop/${e##*/}" >> %{_builddir}/extra-files
done
if [ -x %{buildroot}$res/bin/ccd ]; then
  ln -s ../lib/claude-desktop/resources/bin/ccd %{buildroot}/usr/bin/ccd
  echo /usr/bin/ccd >> %{_builddir}/extra-files
fi

%post
# Same AppArmor userns allowance Anthropic's postinst writes (AppArmor 4 only).
if [ -f /etc/apparmor.d/abi/4.0 ]; then
  cat > /etc/apparmor.d/claude-desktop <<'EOF'
abi <abi/4.0>,
include <tunables/global>

profile claude-desktop /usr/lib/claude-desktop/claude-desktop flags=(unconfined) {
  userns,

  include if exists <local/claude-desktop>
}
EOF
  chmod 0644 /etc/apparmor.d/claude-desktop
  if command -v aa-enabled >/dev/null 2>&1 && aa-enabled --quiet 2>/dev/null; then
    apparmor_parser -r -W -T /etc/apparmor.d/claude-desktop || :
  fi
fi
update-mime-database /usr/share/mime >/dev/null 2>&1 || :
update-desktop-database -q /usr/share/applications >/dev/null 2>&1 || :

%postun
if [ "$1" -eq 0 ]; then
  if [ -f /etc/apparmor.d/claude-desktop ]; then
    command -v apparmor_parser >/dev/null 2>&1 && apparmor_parser -R /etc/apparmor.d/claude-desktop 2>/dev/null || :
    rm -f /etc/apparmor.d/claude-desktop
  fi
fi
update-mime-database /usr/share/mime >/dev/null 2>&1 || :
update-desktop-database -q /usr/share/applications >/dev/null 2>&1 || :

%files -f %{_builddir}/extra-files
/usr/bin/claude-desktop
%dir /usr/lib/claude-desktop
%attr(4755,root,root) /usr/lib/claude-desktop/chrome-sandbox
/usr/share/applications/com.anthropic.Claude.desktop
/usr/share/icons/hicolor/*/apps/claude-desktop.png
/usr/share/pixmaps/claude-desktop.png
%doc /usr/share/doc/claude-desktop
/usr/share/gnome-shell/search-providers/com.anthropic.Claude.search-provider.ini
/usr/share/dbus-1/services/com.anthropic.Claude.SearchProvider.service
/usr/share/mime/packages/com.anthropic.Claude.xml
%dir /usr/share/OVMF
/usr/share/OVMF/OVMF_CODE.fd
/usr/share/OVMF/OVMF_VARS.fd
%ghost %attr(0644,root,root) %config(noreplace) /etc/apparmor.d/claude-desktop
