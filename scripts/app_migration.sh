#!/bin/bash

source /usr/share/yunohost/helpers

# Vendored legacy helper for the jellyseerr -> seerr rename migration.
# Moves files, settings, database and service registration from the old app
# id to the new one; $migration_process is set to 1 when a migration ran.
# usage: ynh_app_migration_migrate --migration_id=<old id> --migration_list=<conf/migration file>

ynh_app_migration_migrate() {

  # Need for end of install
  _ynh_apt_install at


  
  old_app=$YNH_APP_INSTANCE_NAME
  old_app_id=$YNH_APP_ID
  old_app_number=$YNH_APP_INSTANCE_NUMBER

  declare -Ar args_array=( [i]=migration_id= [l]=migration_list= )
  migration_id=""
  migration_list=""
  ynh_handle_getopts_args "$@"

  new_app_id=$(cat ../manifest.toml 2>/dev/null | grep '^id = ' | cut -d\" -f2)

  if [ $old_app_number -eq 1 ]; then
    new_app=$new_app_id
  else
    new_app=${new_app_id}__${old_app_number}
  fi


  migration_process=0

  if [ "$old_app_id" == "$new_app_id" ]
  then
    echo 0
    return 0
  else
    if [ "$old_app_id" != "$migration_id" ]
    then
        ynh_die "Incompatible application for migration from $old_app_id to $new_app_id"
    fi

    ynh_print_info "Migrate from $old_app_id to $new_app_id" >&2


    (yunohost app list | grep -w "id: $new_app") \
    && ynh_die "$new_app is already installed"

    ynh_app_setting_set --key=migration_old_app --value="$old_app"
    ynh_app_setting_set --key=migration_old_app_id --value="$old_app_id"
    ynh_app_setting_set --key=migration_old_app_number --value="$old_app_number"


    local temp_migration_list="$(mktemp)"

    sed '/^#.*\|^$/d' "../conf/migration/$migration_list" > "$temp_migration_list"

    cat "$temp_migration_list"

    local file_to_move=""
    while read file_to_move
    do
        local move_to_destination="${file_to_move//\$app/$new_app}"
        test -e "$move_to_destination" && ynh_die "A file named $move_to_destination already exists."
    done < "$temp_migration_list"


    local settings_dir="/etc/yunohost/apps"
    cp -a "$settings_dir/$old_app" "$settings_dir/$new_app"

    for item in scripts conf doc hooks config_panel.toml manifest.toml; do
    [ -e "../$item" ] || continue
    cp -a "../$item" "$settings_dir/$new_app"
    done

    ynh_replace --match="\(^id: .*\)$old_app" --replace="\1$new_app" --file="$settings_dir/$new_app/settings.yml"

    old_label=$(ynh_app_setting_get --app=$new_app --key=label)
    if [ "${old_label,,}" == "$old_app_id" ]
    then
        new_label=$(echo $new_app_id | cut -c1 | tr [:lower:] [:upper:])$(echo $new_app_id | cut -c2-)
        ynh_app_setting_set --app=$new_app --key=label --value=$new_label
    fi


    while read file_to_move
    do
        move_to_destination="$(eval echo "${file_to_move//\$app/$new_app}")"
        local real_file_to_move="$(eval echo "${file_to_move//\$app/$old_app}")"
        ynh_print_info "Move file $real_file_to_move to $move_to_destination" >&2
        mv "$real_file_to_move" "$move_to_destination"
    done < "$temp_migration_list"


    ynh_replace --match="\(^checksum__etc_nginx.*\)_$old_app" --replace="\1_$new_app" --file="$settings_dir/$new_app/settings.yml"

    ynh_replace --match="\(^checksum__etc_php.*[-_]\)$old_app" --replace="\1$new_app" --file="$settings_dir/$new_app/settings.yml"

    ynh_replace --match="\(^install_dir: .*\)$old_app" --replace="\1$new_app" --file="$settings_dir/$new_app/settings.yml"

    ynh_replace --match="\(^data_dir: .*\)$old_app" --replace="\1$new_app" --file="$settings_dir/$new_app/settings.yml"

    ynh_replace --match="\(^checksum__etc_fail2ban_filter.*\)_$old_app" --replace="\1_$new_app" --file="$settings_dir/$new_app/settings.yml"

    ynh_replace --match="\(^checksum__etc_fail2ban_jail.*\)_$old_app" --replace="\1_$new_app" --file="$settings_dir/$new_app/settings.yml"

    ynh_replace --match="\(^checksum__etc_systemd_system.*\)_$old_app" --replace="\1_$new_app" --file="$settings_dir/$new_app/settings.yml"


    old_db_name=$(ynh_app_setting_get --app=$old_app --key=db_name)
    
    # Check if a database exists before trying to move it
    if [ -n "$old_db_name" ] && mysqlshow | grep -q "^| $old_db_name"
    then
        old_db_user=$old_db_name
        db_pwd=$(ynh_app_setting_get --app=$old_app --key=mysqlpwd)

        new_db_name=$(ynh_sanitize_dbid --db_name=$new_app)
        new_db_user=$new_db_name
        ynh_print_info "Rename the database $db_name to $new_db_name" >&2

        ynh_mysql_dump_db "$old_db_name" > "./dump.sql"

        ynh_mysql_db_shell $new_db_name < "./dump.sql"

        ynh_safe_rm "./dump.sql"
    fi

    ## TODO: do the same for postgresql


	  if ynh_hide_warnings yunohost service status $old_app >/dev/null
	  then
		  ynh_script_progression "Removing $old_app service integration..."
		  yunohost service remove $old_app
	  fi


    app=$new_app

    migration_process=1
  fi
}

ynh_app_migration_post_migrate() {

  old_app=$(ynh_app_setting_get --key=migration_old_app)
  old_app_id=$(ynh_app_setting_get --key=migration_old_app_id)
  old_app_number=$(ynh_app_setting_get --key=migration_old_app_number)

  new_app=$YNH_APP_INSTANCE_NAME
  new_app_id=$YNH_APP_ID


    ynh_print_warn "$old_app has been successfully migrated to $new_app! \
  A last scheduled operation will run in a couple of minutes to finish the \
  migration in YunoHost side. Do not proceed any application operation while \
  you don't see $new_app as installed. \
  You may still see $old_app in the webadmin in the meantime (up to 5 minutes)"

    post_migration=post_migration.sh
    cp ../conf/migration/$post_migration /tmp
    ynh_replace --match="__OLD_APP__" --replace="$old_app" --file=/tmp/$post_migration
    ynh_replace --match="__NEW_APP__" --replace="$app" --file=/tmp/$post_migration
    chmod +x /tmp/$post_migration
    (cd /tmp; echo "/tmp/$post_migration > /tmp/$post_migration.log 2>&1" | at now + 2 minutes)


  ynh_app_setting_delete --key=migration_old_app
  ynh_app_setting_delete --key=migration_old_app_id
  ynh_app_setting_delete --key=migration_old_app_number
}