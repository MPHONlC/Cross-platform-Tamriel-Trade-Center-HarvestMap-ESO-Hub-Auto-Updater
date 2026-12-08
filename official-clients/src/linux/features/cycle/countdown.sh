    if [ "$AUTO_MODE" == "1" ]; then exit 0; fi

    if [ "$CURRENT_TIME" -ge "${TARGET_RUN_TIME:-0}" ]; then
        TARGET_RUN_TIME=$((CURRENT_TIME + 3600))
        write_lttc_config
    fi
    target_time=$TARGET_RUN_TIME
    last_check=$(date +%s)
    check_every=5
    [ "$SILENT" = true ] && check_every=10
    if [ "$SILENT" = false ]; then
        if [ "$IS_STEAM_LAUNCH" = true ]; then
            echo -e " \e[1;97;101m Restarting Sequence in 60 minutes... (Steam Mode) \e[0m\n"
        else
            echo -e " \e[1;97;101m Restarting Sequence in 60 minutes... (Standalone Mode) \e[0m\n"
        fi
    fi

    while [ "$(date +%s)" -lt "$target_time" ]; do
        if [ "$SILENT" = false ]; then
            rem_sec=$((target_time - $(date +%s)))
            printf " \e[1;97;101m Countdown: %02d:%02d \e[0m \e[0;90m(Press 'b' to browse)\e[0m \033[0K\r" \
                   "$((rem_sec / 60))" "$((rem_sec % 60))"
            key=""
            read -t 1 -n 1 -s key 2>/dev/null || true
            if [[ "$key" == "b" || "$key" == "B" ]]; then
                browse_database
                echo -e "\n\e[0;36mResuming countdown...\e[0m"
            fi
        else
            sleep 1
        fi

        current_loop_time=$(date +%s)
        (( current_loop_time - last_check >= check_every )) || continue
        last_check=$current_loop_time
        if [ "$IS_STEAM_LAUNCH" = true ] && ! is_eso_running; then
            local_saved_refresh
            if clients_after_game; then
                [ "$SILENT" = false ] && echo -e "\n \e[33mGame closed. Closing the script...\e[0m"
                exit 0
            fi
            [ "$SILENT" = false ] && echo -e "\e[0;36mResuming countdown...\e[0m"
            continue
        fi
        if [ "$IS_STEAM_LAUNCH" != true ] && clients_watch; then
            [ "$SILENT" = false ] && echo -e "\e[0;36mResuming countdown...\e[0m"
            continue
        fi
        if local_saved_refresh; then
            [ "$SILENT" = false ] && echo -e "\e[0;36mResuming countdown...\e[0m"
        fi
    done 2>/dev/null
