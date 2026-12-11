#!/usr/bin/env bash

# Names and values here come from the installer's own selection lists.
plan_toggle_item() {
    local variable=$1 item=$2 list=${!1}
    if [[ " $list " == *" $item "* ]]; then
        list=" $list "
        list=${list/" $item "/ }
        list=${list# }
        list=${list% }
    else
        list="${list:+$list }$item"
    fi
    printf -v "$variable" '%s' "$list"
}

plan_add_module_row() {
    local module=$1 runtime=$2 mark='[ ]' label
    [[ " $MODULES " != *" $module "* ]] || mark='[x]'
    label="$(module_label "$module") ($module)"
    if [[ "$module" == clash && ( "$runtime" == 1 || "$PROXY_MODE" == env || "$PROXY_MODE" == custom ) ]]; then
        label+=" · 当前代理模式 $PROXY_MODE 已锁定"
    fi
    UI_MENU_LINES+=("$mark $label")
}

plan_edit_components() {
    local module=$1 variable title item mark notice='' UI_MENU_CURSOR=0
    local items=()
    case "$module" in
        tools) variable=TOOLS; title='开发工具'; read -r -a items <<< "$AVAILABLE_TOOLS" ;;
        dotfiles) variable=DOTFILES; title='配置组件'; read -r -a items <<< "$AVAILABLE_DOTFILES" ;;
    esac
    while :; do
        UI_MENU_TITLE="选择${title}"
        UI_MENU_LINES=()
        for item in "${items[@]}"; do
            mark='[ ]'
            [[ " ${!variable} " != *" $item "* ]] || mark='[x]'
            UI_MENU_LINES+=("$mark $item")
        done
        UI_MENU_LINES+=('全选' '清空')
        UI_MENU_HINT="${notice:-空列表提交后会关闭此模块。}  空格选择 · 回车完成"
        ui_menu_read || return 1
        notice=''
        if [[ "$UI_MENU_KEY" == enter ]]; then
            if [[ -z "${!variable}" ]]; then plan_toggle_item MODULES "$module"; fi
            return 0
        fi
        if (( UI_MENU_CURSOR == ${#items[@]} )); then
            if [[ "$module" == dotfiles ]]; then
                DOTFILES=$AVAILABLE_DOTFILES DOTFILES_EXPLICIT=0
            else
                TOOLS=$AVAILABLE_TOOLS
            fi
        elif (( UI_MENU_CURSOR > ${#items[@]} )); then
            printf -v "$variable" '%s' ''
            if [[ "$module" == dotfiles ]]; then DOTFILES_EXPLICIT=1; fi
        else
            item=${items[UI_MENU_CURSOR]}
            if [[ "$module" == tools && "$item" == uv &&
                ( " $TOOLS " == *' modelscope-hub '* || " $TOOLS " == *' huggingface-hub '* ) ]]; then
                notice='所选 Hub 工具需要 uv。'
                continue
            fi
            plan_toggle_item "$variable" "$item"
            if [[ "$module" == tools ]]; then normalize_hub_tools
            else DOTFILES_EXPLICIT=1; fi
        fi
    done
}

plan_toggle_module() {
    local module=$1 runtime=$2
    if [[ "$module" == clash ]]; then
        if [[ "$runtime" == 1 || ( "$PROXY_MODE" != none && "$PROXY_MODE" != clash ) ]]; then
            notice="当前代理模式为 ${PROXY_MODE}，无法切换 Clash 模块。"
            return 0
        fi
        if [[ "$PROXY_MODE" == none ]]; then PROXY_MODE=clash; else PROXY_MODE=none; fi
    fi
    plan_toggle_item MODULES "$module"
    if [[ " $MODULES " == *" $module "* &&
        ( ( "$module" == tools && -z "$TOOLS" ) || ( "$module" == dotfiles && -z "$DOTFILES" ) ) ]]; then
        plan_edit_components "$module" || return 1
    fi
}

edit_install_plan() {
    local editable_modules=$1 runtime=$2 notice='' module action prefix UI_MENU_CURSOR=0
    local actions=()
    while :; do
        read -r -a actions <<< "$editable_modules"
        UI_MENU_TITLE='调整安装计划'
        UI_MENU_LINES=()
        for module in $editable_modules; do plan_add_module_row "$module" "$runtime"; done
        for module in tools dotfiles; do
            [[ " $editable_modules " == *" $module "* ]] || continue
            prefix='选择'
            [[ " $MODULES " == *" $module "* ]] || prefix='启用并选择'
            actions+=("edit_$module")
            if [[ "$module" == tools ]]; then UI_MENU_LINES+=("${prefix}开发工具…")
            else UI_MENU_LINES+=("${prefix}配置组件…"); fi
        done
        if [[ "$runtime" == 0 ]]; then
            actions+=(mirror conflict)
            UI_MENU_LINES+=("镜像：$MIRROR_PROFILE (direct / cn)" "文件冲突策略：$CONFLICT_POLICY (skip / backup)")
            if [[ "$PROXY_MODE" == clash ]]; then
                actions+=(yaml)
                UI_MENU_LINES+=("设置 Clash YAML…  ${CLASH_CONFIG_FILE:-未填写}")
            fi
        fi
        actions+=('done')
        UI_MENU_LINES+=('完成并核对计划')
        UI_MENU_HINT="${notice:+$notice  }空格切换 · 回车完成或打开子页"
        ui_menu_read || return 1
        notice=''
        action=${actions[UI_MENU_CURSOR]}
        case "$action" in
            done) [[ "$UI_MENU_KEY" == enter ]] && return 0 ;;
            edit_tools|edit_dotfiles)
                [[ "$UI_MENU_KEY" == enter ]] || continue
                module=${action#edit_}
                if [[ " $MODULES " != *" $module "* ]]; then plan_toggle_item MODULES "$module"; fi
                plan_edit_components "$module" || return 1
                UI_MENU_CURSOR=$((${#actions[@]} - 1))
                ;;
            yaml)
                [[ "$UI_MENU_KEY" == enter ]] || continue
                UI_MENU_TITLE='设置 Clash YAML'
                UI_MENU_LINES=("当前文件  ${CLASH_CONFIG_FILE:-未填写}")
                UI_MENU_HINT='输入本地 YAML 的绝对路径，直接回车保留当前设置。'
                ui_menu_text || return 1
                if [[ "$UI_MENU_ANSWER" == /* ]]; then CLASH_CONFIG_FILE=$UI_MENU_ANSWER
                elif [[ -n "$UI_MENU_ANSWER" ]]; then notice='Clash YAML 需要绝对路径。'; fi
                ;;
            mirror)
                [[ "$UI_MENU_KEY" == space ]] || return 0
                if [[ "$MIRROR_PROFILE" == direct ]]; then MIRROR_PROFILE=cn; else MIRROR_PROFILE=direct; fi
                ;;
            conflict)
                [[ "$UI_MENU_KEY" == space ]] || return 0
                if [[ "$CONFLICT_POLICY" == skip ]]; then CONFLICT_POLICY=backup; else CONFLICT_POLICY=skip; fi
                ;;
            *)
                [[ "$UI_MENU_KEY" == space ]] || return 0
                plan_toggle_module "$action" "$runtime" || return 1
                ;;
        esac
    done
}
