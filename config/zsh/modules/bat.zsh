if ! (( $+commands[bat] )) && (( $+commands[batcat] )); then
    alias bat=batcat
fi
if [[ -z "${MANPAGER:-}" ]] && (( $+commands[col] )); then
    if (( $+commands[bat] )); then
        export MANPAGER="sh -c 'col -bx | bat -l man -p'"
    elif (( $+commands[batcat] )); then
        export MANPAGER="sh -c 'col -bx | batcat -l man -p'"
    fi
fi
