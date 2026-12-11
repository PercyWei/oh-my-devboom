#!/usr/bin/env bash

AVAILABLE_MODULES='clash base homebrew antidote powerlevel10k tools dotfiles shell'
AVAILABLE_TOOLS='uv fzf rg bat eza tree zoxide zellij nvtop jq yq fd gh modelscope-hub huggingface-hub'
AVAILABLE_DOTFILES='zshrc zshenv git homebrew uv clash eza bat fd zellij huggingface-hub fzf zoxide antidote powerlevel10k'

normalize_hub_tools() {
    local ordered=uv tool
    case " $TOOLS " in
        *' modelscope-hub '*|*' huggingface-hub '*)
            for tool in $TOOLS; do
                [[ "$tool" == uv ]] || ordered="$ordered $tool"
            done
            TOOLS=$ordered
            ;;
    esac
}

set_proxy_setting() {
    local key=$1 value=$2 location=$3
    case "$key" in
        mode)
            case "$value" in
                none|env|custom|clash) PROXY_MODE=$value ;;
                *) log_error "$location: proxy.mode must be none, env, custom or clash"; return 1 ;;
            esac
            ;;
        url)
            if [[ -n "$value" && ! "$value" =~ ^(https?|socks5h?)://[^[:space:][:cntrl:]]+$ ]]; then
                log_error "$location: proxy.url requires an http, https, socks5 or socks5h URL without whitespace or control characters"
                return 1
            fi
            PROXY_URL=$value
            ;;
        start_cmd) PROXY_START_CMD=$value ;;
        stop_cmd) PROXY_STOP_CMD=$value ;;
        on_failure)
            case "$value" in
                continue|fail) PROXY_ON_FAILURE=$value ;;
                *) log_error "$location: proxy.on_failure must be continue or fail"; return 1 ;;
            esac
            ;;
        *) log_error "$location: Unknown proxy setting: $key"; return 1 ;;
    esac
}

load_install_config() {
    local file=$1 line section='' key value raw_value line_number=0 seen=' '
    MODULES=''
    TOOLS=''
    DOTFILES=$AVAILABLE_DOTFILES
    DOTFILES_EXPLICIT=0
    ALLOW_REMOTE=0
    CONFLICT_POLICY=skip
    GITHUB_PROXY=''
    GIT_TIMEOUT=600
    PROXY_MODE='' PROXY_URL='' PROXY_START_CMD='' PROXY_STOP_CMD='' PROXY_ON_FAILURE=continue
    CLASH_CONFIG_FILE=''
    MIRROR_PROFILE=direct
    HOMEBREW_USER_PREFIX=0
    SHELL_SSH_FALLBACK=0
    if [[ ! -f "$file" || ! -r "$file" ]]; then
        log_error "Cannot read installation config: $file"
        return 1
    fi
    if IFS= read -r -d '' line < "$file"; then
        log_error "$file: Unexpected NUL in installation config"
        return 1
    fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        line_number=$((line_number + 1))
        raw_value=${line#*=}
        line=${line%%#*}
        line=${line#"${line%%[![:space:]]*}"}
        line=${line%"${line##*[![:space:]]}"}
        [[ -n "$line" ]] || continue
        case "$line" in
            '[modules]'|'[tools]'|'[proxy]'|'[clash]'|'[options]')
                section=${line#\[}
                section=${section%\]}
                continue
                ;;
            \[*\]) log_error "$file:$line_number: Unknown section: $line"; return 1 ;;
        esac
        if [[ -z "$section" || "$line" != *=* ]]; then
            log_error "$file:$line_number: Expected [section] or key=value"
            return 1
        fi
        key=${line%%=*}
        value=${line#*=}
        key=${key#"${key%%[![:space:]]*}"}
        key=${key%"${key##*[![:space:]]}"}
        case "$section:$key" in
            # Keep shell quoting, substitutions and literal # characters for the child Bash.
            proxy:start_cmd|proxy:stop_cmd) value=$raw_value ;;
            proxy:url) value=${raw_value%%[[:space:]]#*} ;;
        esac
        value=${value#"${value%%[![:space:]]*}"}
        value=${value%"${value##*[![:space:]]}"}
        if [[ "$section" == proxy && "$value" == '#'* ]]; then value=''; fi
        case "$key" in
            ''|*[!a-z0-9_-]*) log_error "$file:$line_number: Invalid key: $key"; return 1 ;;
        esac
        case "$section" in
            modules)
                [[ " $AVAILABLE_MODULES " == *" $key "* ]] || {
                    log_error "$file:$line_number: Unknown module: $key"; return 1;
                }
                ;;
            tools)
                [[ " $AVAILABLE_TOOLS " == *" $key "* ]] || {
                    log_error "$file:$line_number: Unknown tool: $key"; return 1;
                }
                ;;
            options)
                case "$key" in
                    allow_remote|conflict|github_proxy|git_timeout|mirror_profile|homebrew_user_prefix|shell_ssh_fallback) ;;
                    *) log_error "$file:$line_number: Unknown option: $key"; return 1 ;;
                esac
                ;;
            clash)
                [[ "$key" == config_file ]] || {
                    log_error "$file:$line_number: Unknown clash setting: $key"; return 1;
                }
                ;;
        esac
        if [[ "$seen" == *" $section.$key "* ]]; then
            log_error "$file:$line_number: Duplicate key: $section.$key"
            return 1
        fi
        seen="$seen$section.$key "
        if [[ "$section" == proxy ]]; then
            set_proxy_setting "$key" "$value" "$file:$line_number" || return 1
        elif [[ "$section:$key" == clash:config_file ]]; then
            if [[ -n "$value" && "$value" != /* ]]; then
                log_error "$file:$line_number: clash.config_file must be empty or an absolute path"
                return 1
            fi
            CLASH_CONFIG_FILE=$value
        elif [[ "$section:$key" == options:conflict ]]; then
            case "$value" in
                skip|backup) CONFLICT_POLICY=$value ;;
                *) log_error "$file:$line_number: conflict must be skip or backup"; return 1 ;;
            esac
        elif [[ "$section:$key" == options:github_proxy ]]; then
            if [[ -n "$value" && ! "$value" =~ ^https://[^/:@?[:space:]]+(:[0-9]+)?/([^@?[:space:]]*/)?$ ]]; then
                log_error "$file:$line_number: github_proxy must be empty or an HTTPS URL prefix ending in /, without credentials, spaces or query parameters"
                return 1
            fi
            GITHUB_PROXY=$value
        elif [[ "$section:$key" == options:git_timeout ]]; then
            if [[ ! "$value" =~ ^[1-9][0-9]*$ ]]; then
                log_error "$file:$line_number: git_timeout must be a positive integer in seconds"
                return 1
            fi
            GIT_TIMEOUT=$value
        elif [[ "$section:$key" == options:mirror_profile ]]; then
            case "$value" in
                direct|cn) MIRROR_PROFILE=$value ;;
                *) log_error "$file:$line_number: mirror_profile must be direct or cn"; return 1 ;;
            esac
        else
            case "$value" in
                true)
                    case "$section" in
                        modules) MODULES="${MODULES:+$MODULES }$key" ;;
                        tools) TOOLS="${TOOLS:+$TOOLS }$key" ;;
                        options)
                            case "$key" in
                                allow_remote) ALLOW_REMOTE=1 ;;
                                homebrew_user_prefix) HOMEBREW_USER_PREFIX=1 ;;
                                shell_ssh_fallback) SHELL_SSH_FALLBACK=1 ;;
                            esac
                            ;;
                    esac
                    ;;
                false) ;;
                *) log_error "$file:$line_number: $section.$key must be true or false"; return 1 ;;
            esac
        fi
    done < "$file" || return 1
}
