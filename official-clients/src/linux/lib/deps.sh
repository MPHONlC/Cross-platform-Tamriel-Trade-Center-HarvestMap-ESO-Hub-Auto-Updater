LTOC_FLATPAK_WINE="org.winehq.Wine"
LTOC_FLATHUB_URL="https://dl.flathub.org/repo/flathub.flatpakrepo"

pkg_manager() {
    local pm
    for pm in pacman apt-get dnf zypper xbps-install; do
        command -v "$pm" >/dev/null 2>&1 && { printf '%s' "$pm"; return 0; }
    done
    return 1
}

system_is_immutable() {
    is_steamos && return 0
    [ -e /run/ostree-booted ] && return 0
    [ -e /etc/NIXOS ] && return 0
    command -v transactional-update >/dev/null 2>&1 && return 0
    return 1
}

as_root() {
    if [ "$(id -u)" = "0" ]; then "$@"
    elif command -v sudo >/dev/null 2>&1; then sudo "$@"
    elif command -v pkexec >/dev/null 2>&1; then pkexec "$@"
    else return 1; fi
}

deps_packages() {
    case "$1:$(pkg_manager)" in
        wine:pacman|wine:zypper|wine:xbps-install) printf 'wine wine-mono' ;;
        wine:apt-get|wine:dnf) printf 'wine' ;;
        fuse:pacman) printf 'fuse2' ;;
        fuse:apt-get) if apt-cache show libfuse2t64 >/dev/null 2>&1; then printf 'libfuse2t64'; else printf 'libfuse2'; fi ;;
        fuse:dnf) printf 'fuse-libs' ;;
        fuse:zypper) printf 'libfuse2' ;;
        fuse:xbps-install) printf 'fuse' ;;
    esac
}

pkg_install_text() {
    case "$(pkg_manager)" in
        pacman) printf 'sudo pacman -S --needed %s' "$*" ;;
        apt-get) printf 'sudo apt-get update && sudo apt-get install %s' "$*" ;;
        dnf) printf 'sudo dnf install %s' "$*" ;;
        zypper) printf 'sudo zypper install %s' "$*" ;;
        xbps-install) printf 'sudo xbps-install -S %s' "$*" ;;
    esac
}

pkg_install() {
    case "$(pkg_manager)" in
        pacman) as_root pacman -S --needed "$@" ;;
        apt-get) as_root apt-get update && as_root apt-get install -y "$@" ;;
        dnf) as_root dnf install -y "$@" ;;
        zypper) as_root zypper --non-interactive install "$@" ;;
        xbps-install) as_root xbps-install -Sy "$@" ;;
        *) return 1 ;;
    esac
}

have_native_wine() { command -v wine >/dev/null 2>&1 && command -v wineserver >/dev/null 2>&1; }
have_flatpak_wine() { command -v flatpak >/dev/null 2>&1 && flatpak info "$LTOC_FLATPAK_WINE" >/dev/null 2>&1; }

wine_detect() {
    case "$WINE_RUNNER" in
        native) have_native_wine && return 0 ;;
        flatpak) have_flatpak_wine && return 0 ;;
    esac
    if have_native_wine; then WINE_RUNNER="native"
    elif have_flatpak_wine; then WINE_RUNNER="flatpak"
    else WINE_RUNNER=""; return 1; fi
    CONFIG_CHANGED=true
    return 0
}

wine_version_text() {
    if [ "$WINE_RUNNER" = "flatpak" ]; then
        printf 'Flatpak %s %s' "$LTOC_FLATPAK_WINE" "$(flatpak info "$LTOC_FLATPAK_WINE" 2>/dev/null | awk -F': *' '/^ *Version:/ { print $2; exit }')"
    else
        printf '%s' "$(wine --version 2>/dev/null)"
    fi
}

have_libfuse2() {
    { ldconfig -p 2>/dev/null || /sbin/ldconfig -p 2>/dev/null; } | grep -q 'libfuse\.so\.2' && return 0
    local d
    for d in /usr/lib /usr/lib64 /usr/lib/x86_64-linux-gnu /lib/x86_64-linux-gnu /lib64 /usr/lib/aarch64-linux-gnu; do
        ls "$d"/libfuse.so.2* >/dev/null 2>&1 && return 0
    done
    return 1
}

appimage_can_mount() { have_libfuse2 && command -v fusermount >/dev/null 2>&1; }

flatpak_wine_branch() {
    local b
    b=$(timeout 120 flatpak remote-ls --user flathub --app --columns=ref 2>/dev/null \
        | grep -oE "${LTOC_FLATPAK_WINE//./\\.}/x86_64/stable-[0-9]+\.[0-9]+" | sed 's#.*/##' | sort -V | tail -n 1)
    printf '%s' "${b:-stable-25.08}"
}

flatpak_wine_install() {
    local branch
    command -v flatpak >/dev/null 2>&1 || return 1
    flatpak remote-add --user --if-not-exists flathub "$LTOC_FLATHUB_URL" || return 1
    echo -e "\e[0;36m-> Looking up the newest Wine on Flathub...\e[0m"
    branch="$(flatpak_wine_branch)"
    echo -e "\e[0;36m-> flatpak install --user flathub $LTOC_FLATPAK_WINE//$branch\e[0m"
    flatpak install --user -y flathub "$LTOC_FLATPAK_WINE//$branch" || return 1
    write_ttc_log "INFO" "Installed $LTOC_FLATPAK_WINE//$branch from Flathub for TTC's Client.exe."
    have_flatpak_wine
}

deps_ask() {
    local ans
    read -r -p "$1 (y/N): " ans < /dev/tty
    [[ "$ans" =~ ^[Yy]$ ]]
}

deps_offer_wine() {
    local pkgs
    wine_detect && return 0
    echo -e "\n\e[0;33m[!] TTC's Client.exe is a Windows program and needs Wine, which isn't installed.\e[0m"
    write_ttc_log "WARN" "Wine is missing (no wine/wineserver, no $LTOC_FLATPAK_WINE Flatpak)."
    pkgs="$(deps_packages wine)"
    if ! system_is_immutable && [ -n "$pkgs" ]; then
        echo -e "Missing: \e[0;35m$pkgs\e[0m"
        echo -e "Command: \e[0;35m$(pkg_install_text $pkgs)\e[0m"
        if deps_ask "Install them now? You'll be asked for your password"; then
            if pkg_install $pkgs && wine_detect; then
                echo -e "\e[0;32m[+] Wine installed: $(wine_version_text)\e[0m"
                write_ttc_log "INFO" "Installed $pkgs with $(pkg_manager)."
                return 0
            fi
            echo -e "\e[0;31m[-] The install didn't finish.\e[0m"
            write_ttc_log "ERROR" "Installing $pkgs with $(pkg_manager) failed."
        fi
    fi
    if command -v flatpak >/dev/null 2>&1; then
        echo -e "Wine is also available as a Flatpak from Flathub \e[0;90m(installs for your user only, no password needed)\e[0m."
        if deps_ask "Install Wine from Flathub?"; then
            if flatpak_wine_install && wine_detect; then
                echo -e "\e[0;32m[+] Wine installed: $(wine_version_text)\e[0m"
                return 0
            fi
            echo -e "\e[0;31m[-] The Flatpak install didn't finish.\e[0m"
            write_ttc_log "ERROR" "Installing $LTOC_FLATPAK_WINE from Flathub failed."
        fi
    else
        echo -e "\e[0;90mInstall Wine (and Wine Mono) with your system's package manager, then run setup again.\e[0m"
    fi
    return 1
}

deps_offer_fuse() {
    local pkgs
    appimage_can_mount && return 0
    echo -e "\n\e[0;33m[!] The ESO-Hub AppImage needs FUSE 2 (libfuse.so.2 and fusermount) to start quickly, and it isn't installed.\e[0m"
    write_ttc_log "WARN" "FUSE 2 is missing; the ESO-Hub AppImage will unpack itself on every start instead."
    pkgs="$(deps_packages fuse)"
    if ! system_is_immutable && [ -n "$pkgs" ]; then
        echo -e "Missing: \e[0;35m$pkgs\e[0m"
        echo -e "Command: \e[0;35m$(pkg_install_text $pkgs)\e[0m"
        if deps_ask "Install it now? You'll be asked for your password"; then
            if pkg_install $pkgs && appimage_can_mount; then
                echo -e "\e[0;32m[+] FUSE 2 installed.\e[0m"
                write_ttc_log "INFO" "Installed $pkgs with $(pkg_manager)."
                return 0
            fi
            echo -e "\e[0;31m[-] The install didn't finish.\e[0m"
            write_ttc_log "ERROR" "Installing $pkgs with $(pkg_manager) failed."
        fi
    fi
    echo -e "\e[0;90mWithout it the client still runs: it unpacks itself to a temporary folder each time, so it starts a bit slower.\e[0m"
    return 1
}
