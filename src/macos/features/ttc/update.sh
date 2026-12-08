    if [ "$HAS_TTC" = "false" ]; then
        ui_echo "\e[1m\e[97m [1/4] & [2/4] Updating TTC Data (SKIPPED)\e[0m"
        ui_echo " \e[31m[-] TamrielTradeCentre not enabled.\e[0m\n"
        ttc_mark up "$(ttc_regions)" Skipped
        ttc_status_lines
    else
        ttc_local_stage

        srv_list=()
        ttc_checked=false
        ttc_check_age=$((CURRENT_TIME - ${TTC_LAST_CHECK:-0}))
        if [ "$ttc_check_age" -ge 0 ] && [ "$ttc_check_age" -lt "$TTC_CHECK_EVERY" ]; then
            ui_echo "\e[1m\e[97m [2/4] Updating your Local TTC Data \e[0m"
            ui_echo " \e[90mTTC's price tables were checked $((ttc_check_age / 60)) min ago and change about once a day. \e[35mNext check in $(( (TTC_CHECK_EVERY - ttc_check_age + 59) / 60 )) min.\e[0m\n"
            write_ttc_log "INFO" "TTC price tables: checked $((ttc_check_age / 60)) min ago, next check in $(( (TTC_CHECK_EVERY - ttc_check_age + 59) / 60 )) min."
        else
            ui_echo "\e[1m\e[97m [2/4] Updating your Local TTC Data \e[0m\n \e[33mChecking TTC Server...\e[0m"
            TTC_LAST_CHECK="$CURRENT_TIME"
            CONFIG_CHANGED=true
            ttc_checked=true
            if [ "$AUTO_SRV" == "1" ] || [ "$AUTO_SRV" == "3" ]; then srv_list+=("NA"); fi
            if [ "$AUTO_SRV" == "2" ] || [ "$AUTO_SRV" == "3" ]; then srv_list+=("EU"); fi
        fi

        needs_dl=false
        dl_na=false
        dl_eu=false
        
        s_ver_na="0"; s_ver_eu="0"
        for srv in ${srv_list[@]+"${srv_list[@]}"}; do
            api_domain="us.tamrieltradecentre.com"
            if [ "$srv" == "EU" ]; then api_domain="eu.tamrieltradecentre.com"; fi
            
            ttc_client_id; [ -n "${TTC_CLIENT_VERSION:-}" ] || ttc_client_version; ttc_client_headers
            API_RESP=$(curl -s -m 10 "${TTC_HEADERS[@]}" "https://$api_domain/api/GetTradeClientVersion" 2>/dev/null)
            s_ver=$(echo "$API_RESP" | grep -o '"PriceTableVersion":[^,}]*' | cut -d':' -f2 | tr -d ' ' | tr -d '"')
            
            if [ -z "$s_ver" ] || ! [[ "$s_ver" =~ ^[0-9]+$ ]]; then
                s_ver="0"
                ui_echo " \e[31m[-] Could not fetch TTC version for $srv.\e[0m"
            fi
            
            if [ "$srv" == "NA" ]; then s_ver_na="$s_ver"; else s_ver_eu="$s_ver"; fi
            if [ "$s_ver" != "0" ]; then
                if [ "$srv" == "NA" ]; then TTC_SRV_VER_NA="$s_ver"; else TTC_SRV_VER_EU="$s_ver"; fi
            fi
            
            pt_file="$ADDON_DIR/TamrielTradeCentre/PriceTable${srv}.lua"
            loc_ver="$(ttc_price_table_version "$pt_file")"
            
            loc_disp="$loc_ver"
            [ "$loc_ver" = "0" ] && loc_disp="None"
            s_ver_disp="$s_ver"
            [ "$s_ver" = "0" ] && s_ver_disp="Error"
            
            s_col="\e[92m"; [ "$s_ver" = "0" ] && s_col="\e[31m"
            loc_col="\e[92m"; { [ "$s_ver" != "0" ] && [ "$s_ver" != "$loc_ver" ]; } && loc_col="\e[31m"
            
            ui_echo " \t\e[90mServer Version ($srv): ${s_col}$s_ver_disp\e[0m"
            ui_echo " \t\e[90mLocal Version ($srv):  ${loc_col}$loc_disp\e[0m"
            if [ "$s_ver" = "0" ]; then pt_state="couldn't read the server version"
            elif [ "$s_ver" -gt "$loc_ver" ] 2>/dev/null; then pt_state="a newer table is available"
            else pt_state="up to date"; fi
            write_ttc_log "INFO" "TTC $srv price table: server version $s_ver_disp, local version $loc_disp, $pt_state."
            
            if [ "$s_ver" != "0" ] && [ "$s_ver" -gt "$loc_ver" ] 2>/dev/null; then 
                needs_dl=true
                if [ "$srv" == "NA" ]; then dl_na=true; fi
                if [ "$srv" == "EU" ]; then dl_eu=true; fi
            fi
        done

        if [ "$needs_dl" = true ]; then
                ui_echo " \e[92mNew TTC Price Table available \e[0m"
                ttc_diff=$((CURRENT_TIME - TTC_LAST_DOWNLOAD))
                
                if [ "$ENABLE_LOCAL_MODE" = true ]; then
                    ui_echo " \e[90m[Local Mode] Download Skipped.\e[0m\n"
                elif [ "$ttc_diff" -lt 3600 ] && [ "$ttc_diff" -ge 0 ]; then
                    wait_m=$(( (3600 - ttc_diff) / 60 ))
                    [ "$dl_na" = true ] && ttc_mark dl NA Cooldown
                    [ "$dl_eu" = true ] && ttc_mark dl EU Cooldown
                    ui_echo " \e[33mdownload is on cooldown ($wait_m min). \e[35mSkipping.\e[0m\n"
                else
                    success_all=true
                    TEMP_DIR_USED=true
                    rate_limit=false
                    
                    for srv in "${srv_list[@]}"; do
                        if [ "$srv" == "NA" ] && [ "$dl_na" = false ]; then continue; fi
                        if [ "$srv" == "EU" ] && [ "$dl_eu" = false ]; then continue; fi
                        
                        if [ "$srv" == "NA" ]; then
                            dl_url="https://us.tamrieltradecentre.com/Download/PriceTable"
                        else
                            dl_url="https://eu.tamrieltradecentre.com/Download/PriceTable"
                        fi
                        
                        start_spinner "Downloading TTC Price Table ($srv)..."
                        ttc_client_headers
                        curl -s -f "${TTC_HEADERS[@]}" -L -o "TTC-data-${srv}.zip" "$dl_url"
                        c_exit=$?
                        
                        success=false
                        if [ $c_exit -eq 22 ]; then
                            rate_limit=true
                            ttc_mark dl "$srv" RateLimit
                            stop_spinner 1 "TTC Rate Limit reached ($srv)"
                            success_all=false; break
                        elif [ $c_exit -eq 0 ] && unzip -t "TTC-data-${srv}.zip" >/dev/null 2>&1; then
                            success=true
                        fi
                        
                        if [ "$success" = false ] && [ "$rate_limit" = false ]; then
                            stop_spinner 1 "Primary UA blocked ($srv)"
                            start_spinner "Retrying with fallback User-Agent ($srv)..."
                            for UA in "${shuffled_uas[@]}"; do
                                curl -s -f -H "User-Agent: $UA" -L -o "TTC-data-${srv}.zip" "$dl_url"
                                c_exit=$?
                                if [ $c_exit -eq 22 ]; then
                                    rate_limit=true
                                    ttc_mark dl "$srv" RateLimit
                                    stop_spinner 1 "TTC Rate Limit reached ($srv)"
                                    success_all=false; break 2
                                elif [ $c_exit -eq 0 ] && unzip -t "TTC-data-${srv}.zip" >/dev/null 2>&1; then
                                    success=true; break
                                fi
                            done
                        fi
                        
                        if [ "$success" = true ]; then
                            unzip -o "TTC-data-${srv}.zip" -d "TTC_Extracted_${srv}" > /dev/null
                            ttc_mark dl "$srv" Updated
                            stop_spinner 0 "TTC Updated ($srv)"
                        else
                            ttc_mark dl "$srv" Failed
                            stop_spinner 1 "TTC download failed ($srv)"
                            success_all=false
                        fi
                    done
                    
                    has_na=false; [ -d "TTC_Extracted_NA" ] && has_na=true
                    has_eu=false; [ -d "TTC_Extracted_EU" ] && has_eu=true
                    
                    if [ "$success_all" = true ] || [ "$has_na" = true ] || [ "$has_eu" = true ]; then
                        mkdir -p "$ADDON_DIR/TamrielTradeCentre"
                        
                        if [ "$has_na" = true ]; then
                            cp -R TTC_Extracted_NA/. "$ADDON_DIR/TamrielTradeCentre/"
                        fi
                        
                        if [ "$has_eu" = true ]; then
                            cp -R TTC_Extracted_EU/. "$ADDON_DIR/TamrielTradeCentre/"
                        fi
                        
                        TTC_LAST_DOWNLOAD=$CURRENT_TIME
                        CONFIG_CHANGED=true
                        echo ""
                    fi
                fi
            elif [ "$ttc_checked" = true ]; then
                ui_echo " \e[90mNo changes detected. \e[92mLocal PriceTable is up-to-date.\e[0m\n"
            fi
        ttc_status_lines
        fi
