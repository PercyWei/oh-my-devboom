#!/usr/bin/env bash

find_brew() {
    local candidate
    local candidates=()
    if have brew; then
        command -v brew
        return 0
    fi
    if [ -n "${BREW_SEARCH_PATHS+x}" ]; then
        if [ -n "$BREW_SEARCH_PATHS" ]; then
            IFS=: read -r -a candidates < <(printf '%s\n' "$BREW_SEARCH_PATHS")
            if [[ "${#candidates[@]}" -gt 0 ]]; then
                for candidate in "${candidates[@]}"; do
                    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
                        printf '%s\n' "$candidate"
                        return 0
                    fi
                done
            fi
        fi
        return 2
    fi
    if [ "$OS" = macos ]; then
        if [ -x /opt/homebrew/bin/brew ]; then printf '%s\n' /opt/homebrew/bin/brew
        elif [ -x /usr/local/bin/brew ]; then printf '%s\n' /usr/local/bin/brew
        else return 2; fi
    else
        if [ -x /home/linuxbrew/.linuxbrew/bin/brew ]; then printf '%s\n' /home/linuxbrew/.linuxbrew/bin/brew
        elif [ -x "$HOME/.linuxbrew/bin/brew" ]; then printf '%s\n' "$HOME/.linuxbrew/bin/brew"
        else return 2; fi
    fi
}

activate_brew() {
    local brew_bin brew_env
    brew_bin=$(find_brew) || return $?
    brew_env=$("$brew_bin" shellenv) || return 1
    eval "$brew_env"
}

detect_system() {
    local action=${1:-install} brew_bin release_file=${OS_RELEASE_FILE:-/etc/os-release}
    case "$(uname -s)" in
        Linux) OS=linux ;;
        Darwin) OS=macos ;;
        *) log_error 'Unsupported platform: only Linux and macOS are supported.'; return 1 ;;
    esac
    case "$(uname -m)" in
        x86_64|amd64) ARCH=x86_64 ;;
        arm64|aarch64) ARCH=aarch64 ;;
        *) ARCH=$(uname -m) ;;
    esac
    DISTRO=$OS
    if [[ "$OS" == linux && -f "$release_file" && -r "$release_file" ]]; then
        if [[ "$action" == install ]]; then
            DISTRO=$(
                # shellcheck source=/dev/null
                . "$release_file"
                printf '%s' "${ID:-linux}"
            )
        else
            DISTRO=$(awk '/^ID=/ {
                value = substr($0, 4)
                gsub(/^["\047]|["\047]$/, "", value)
                if (value ~ /^[a-z0-9._-]+$/) print value
                exit
            }' "$release_file")
            DISTRO=${DISTRO:-linux}
        fi
    fi
    USER_ID=$(id -u)
    HAS_SUDO=0
    if have sudo; then HAS_SUDO=1; fi
    IN_CONTAINER=0
    if [ -e /.dockerenv ] || [ -e /run/.containerenv ] || [ -n "${container:-}" ] ||
        { [ "$OS" = linux ] && have systemd-detect-virt && systemd-detect-virt --container --quiet; }; then
        IN_CONTAINER=1
    fi
    if [[ "$action" == install ]]; then
        activate_brew || true
    elif ! have brew && brew_bin=$(find_brew); then
        # Inspection discovers a local Homebrew without running shellenv.
        export PATH="${brew_bin%/*}:$PATH"
    fi
    PACKAGE_MANAGER=none
    if [ "$OS" = macos ]; then
        if have brew; then PACKAGE_MANAGER=brew; fi
    else
        local manager
        for manager in apt-get dnf yum pacman zypper apk brew; do
            if have "$manager"; then PACKAGE_MANAGER=$manager; break; fi
        done
    fi
    PACKAGES_REFRESHED=0
}
