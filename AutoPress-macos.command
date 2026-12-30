#!/usr/bin/env bash
set -Eeuo pipefail

# ==================== SETTINGS ====================
ADMIN_USER="admin"
ADMIN_PASS="Admin@1234"
ADMIN_EMAIL="admin@example.com"
WP_ZIP_URL="https://wordpress.org/latest.zip"
# ==================================================

LOG_FILE="${TMPDIR:-/tmp}/wp-setup-$(date +%Y%m%d-%H%M%S).log"
TOTAL_STEPS=7

# Colors (disabled if not a terminal)
if [ -t 1 ]; then
    C_GRAY='\033[0;37m'
    C_GREEN='\033[0;32m'
    C_YELLOW='\033[1;33m'
    C_RED='\033[0;31m'
    C_CYAN='\033[0;36m'
    C_RESET='\033[0m'
else
    C_GRAY='' C_GREEN='' C_YELLOW='' C_RED='' C_CYAN='' C_RESET=''
fi

lower() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

trim() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

log() {
    local msg="$1"
    local level="${2:-INFO}"
    local ts line color
    ts="$(date +%H:%M:%S)"
    printf -v line '[%s] [%-5s] %s' "$ts" "$level" "$msg"
    case "$level" in
        OK)    color="$C_GREEN" ;;
        WARN)  color="$C_YELLOW" ;;
        ERROR) color="$C_RED" ;;
        *)     color="$C_GRAY" ;;
    esac
    printf '%b%s%b\n' "$color" "$line" "$C_RESET"
    printf '%s\n' "$line" >> "$LOG_FILE" 2>/dev/null || true
}

bar() {
    local label="$1"
    local pct="$2"
    (( pct < 0 )) && pct=0
    (( pct > 100 )) && pct=100
    local fill=$(( pct * 30 / 100 ))
    local empty=$(( 30 - fill ))
    local hashes="" dashes=""
    (( fill > 0 )) && printf -v hashes '%*s' "$fill" '' && hashes="${hashes// /#}"
    (( empty > 0 )) && printf -v dashes '%*s' "$empty" '' && dashes="${dashes// /-}"
    printf '\r  %b%-12s [%s%s] %3d%%%b' "$C_CYAN" "$label" "$hashes" "$dashes" "$pct" "$C_RESET"
}

step() {
    local n="$1"
    local title="$2"
    echo ""
    bar "Overall" $(( (n - 1) * 100 / TOTAL_STEPS ))
    echo ""
    log "STEP $n/$TOTAL_STEPS - $title"
}

# ---------- Cleanup / Rollback ----------
CREATED_DIR=""
CREATED_DB=""
TMP_ZIP=""
TMP_STAGING=""
TMP_PHP=""

cleanup_temp() {
    [ -n "$TMP_PHP" ] && [ -f "$TMP_PHP" ] && rm -f "$TMP_PHP" || true
    [ -n "$TMP_ZIP" ] && [ -f "$TMP_ZIP" ] && rm -f "$TMP_ZIP" || true
    [ -n "$TMP_STAGING" ] && [ -d "$TMP_STAGING" ] && rm -rf "$TMP_STAGING" || true
}

on_error() {
    local exit_code=$?
    echo ""
    log "Setup failed (exit code $exit_code)." "ERROR"
    if [ -n "$CREATED_DIR" ] || [ -n "$CREATED_DB" ]; then
        local ans=""
        read -r -p "Remove the half-created project folder and database? (y/N): " ans || true
        if [ "$(lower "$ans")" = "y" ]; then
            if [ -n "$CREATED_DB" ]; then
                sql_exec "DROP DATABASE IF EXISTS \`$CREATED_DB\`" >/dev/null 2>&1 && log "Dropped $CREATED_DB" || true
            fi
            if [ -n "$CREATED_DIR" ] && [ -d "$CREATED_DIR" ]; then
                rm -rf "$CREATED_DIR" && log "Removed $CREATED_DIR" || true
            fi
        fi
    fi
    cleanup_temp
    log "Full log: $LOG_FILE"
    exit "$exit_code"
}

trap cleanup_temp EXIT
trap on_error ERR

# ---------- Helpers ----------
has_cmd() { command -v "$1" >/dev/null 2>&1; }

get_listen_port() {
    local pid="$1"
    local preferred="$2"
    local fallback="$3"
    local ports=""

    if has_cmd lsof; then
        ports="$(lsof -nP -iTCP -sTCP:LISTEN -a -p "$pid" 2>/dev/null | awk 'NR>1 { split($9, a, ":"); print a[length(a)] }' | sort -nu || true)"
    fi

    if [ -n "$ports" ]; then
        if printf '%s\n' "$ports" | grep -qx "$preferred"; then
            echo "$preferred"
            return
        fi
        local other
        other="$(printf '%s\n' "$ports" | grep -vE '^(443|33060)$' | head -n1 || true)"
        if [ -n "$other" ]; then
            echo "$other"
            return
        fi
    fi
    echo "$fallback"
}

find_latest_mamp_php() {
    local base="/Applications/MAMP/bin/php"
    if [ ! -d "$base" ]; then return; fi
    local best=""
    for d in "$base"/php*; do
        if [ -x "$d/bin/php" ]; then
            best="$d/bin/php"
        fi
    done
    if [ -n "$best" ]; then echo "$best"; fi
}

# ---------- Stack / Web Server Detection ----------
# Populates STACK_TYPES, STACK_WEBS, STACK_PHPS, STACK_HTTP_PORTS
detect_web_stacks() {
    STACK_TYPES=()
    STACK_WEBS=()
    STACK_PHPS=()
    STACK_HTTP_PORTS=()

    # 1. MAMP (/Applications/MAMP)
    if [ -d "/Applications/MAMP/htdocs" ]; then
        local mamp_pid=""
        mamp_pid="$(ps -axo pid=,command= | awk '$0 ~ /\/Applications\/MAMP\/Library\/bin\/httpd/ { print $1; exit }')"
        if [ -n "$mamp_pid" ]; then
            local port php_bin
            port="$(get_listen_port "$mamp_pid" 8888 8888)"
            php_bin="$(find_latest_mamp_php)"
            [ -z "$php_bin" ] && php_bin="$(command -v php || true)"
            log "MAMP (/Applications/MAMP): Apache running (port $port)"
            STACK_TYPES+=("MAMP")
            STACK_WEBS+=("/Applications/MAMP/htdocs")
            STACK_PHPS+=("$php_bin")
            STACK_HTTP_PORTS+=("$port")
        else
            log "MAMP (/Applications/MAMP): Apache STOPPED"
        fi
    fi

    # 2. XAMPP for macOS (/Applications/XAMPP)
    if [ -d "/Applications/XAMPP/xamppfiles/htdocs" ]; then
        local xampp_pid=""
        xampp_pid="$(ps -axo pid=,command= | awk '$0 ~ /\/Applications\/XAMPP\/xamppfiles\/bin\/httpd/ { print $1; exit }')"
        if [ -n "$xampp_pid" ]; then
            local port
            port="$(get_listen_port "$xampp_pid" 80 80)"
            log "XAMPP (/Applications/XAMPP): Apache running (port $port)"
            STACK_TYPES+=("XAMPP")
            STACK_WEBS+=("/Applications/XAMPP/xamppfiles/htdocs")
            STACK_PHPS+=("/Applications/XAMPP/xamppfiles/bin/php")
            STACK_HTTP_PORTS+=("$port")
        else
            log "XAMPP (/Applications/XAMPP): Apache STOPPED"
        fi
    fi

    # 3. Homebrew / System Apache (httpd)
    local sys_apache_pid=""
    sys_apache_pid="$(ps -axo pid=,command= | awk '($2 ~ /(^|\/)httpd$/ && $0 !~ /\/Applications\/(MAMP|XAMPP)\//) { print $1; exit }')"
    if [ -n "$sys_apache_pid" ]; then
        local web_root=""
        for d in /opt/homebrew/var/www /usr/local/var/www /Library/WebServer/Documents; do
            if [ -d "$d" ]; then web_root="$d"; break; fi
        done
        if [ -n "$web_root" ]; then
            local port php_bin
            port="$(get_listen_port "$sys_apache_pid" 80 80)"
            php_bin="$(command -v php || true)"
            log "Apache ($web_root): running (port $port)"
            STACK_TYPES+=("Apache")
            STACK_WEBS+=("$web_root")
            STACK_PHPS+=("$php_bin")
            STACK_HTTP_PORTS+=("$port")
        fi
    fi

    # 4. Homebrew Nginx
    local nginx_pid=""
    nginx_pid="$(ps -axo pid=,command= | awk '$2 ~ /(^|\/)nginx$/ { print $1; exit }')"
    if [ -n "$nginx_pid" ]; then
        local web_root=""
        for d in /opt/homebrew/var/www /usr/local/var/www; do
            if [ -d "$d" ]; then web_root="$d"; break; fi
        done
        if [ -n "$web_root" ]; then
            local port php_bin
            port="$(get_listen_port "$nginx_pid" 80 80)"
            php_bin="$(command -v php || true)"
            log "Nginx ($web_root): running (port $port)"
            STACK_TYPES+=("Nginx")
            STACK_WEBS+=("$web_root")
            STACK_PHPS+=("$php_bin")
            STACK_HTTP_PORTS+=("$port")
        fi
    fi
}

select_web_stack() {
    while true; do
        detect_web_stacks
        local count=${#STACK_TYPES[@]}
        if (( count == 1 )); then
            SELECTED_STACK_IDX=0
            return
        elif (( count > 1 )); then
            echo ""
            local i=0
            while (( i < count )); do
                printf '  %d. %-8s (%s, port %s)\n' $((i+1)) "${STACK_TYPES[$i]}" "${STACK_WEBS[$i]}" "${STACK_HTTP_PORTS[$i]}"
                i=$((i+1))
            done
            while true; do
                local c=""
                read -r -p "Which web server do you want to use? (1-$count): " c
                if [[ "$c" =~ ^[0-9]+$ ]] && (( c >= 1 && c <= count )); then
                    SELECTED_STACK_IDX=$((c - 1))
                    return
                fi
            done
        fi

        log "No running web server (MAMP/XAMPP/Homebrew Apache or Nginx) was found." "WARN"
        log "Start MAMP/XAMPP or run 'brew services start httpd' / 'sudo apachectl start'." "WARN"
        local ans=""
        read -r -p "Press Enter to check again, or type Q to quit: " ans
        if [ "$(lower "$ans")" = "q" ]; then exit 1; fi
    done
}

# ---------- Database Detection ----------
# Populates DB_TYPES, DB_VERS, DB_EXES, DB_PORTS, DB_FROMS
detect_db_servers() {
    DB_TYPES=()
    DB_VERS=()
    DB_EXES=()
    DB_PORTS=()
    DB_FROMS=()

    local seen_exes=""
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        local pid exe
        pid="$(awk '{print $1}' <<< "$line")"
        exe="$(awk '{print $2}' <<< "$line")"
        [ -z "$exe" ] && continue
        case "$seen_exes" in
            *"|$exe|"*) continue ;;
        esac
        seen_exes="${seen_exes}|$exe|"

        local ver_out db_type db_ver db_port db_from
        ver_out="$("$exe" --version 2>&1 || true)"
        if [[ "$ver_out" == *MariaDB* ]] || [[ "$exe" == *mariadb* ]]; then
            db_type="MariaDB"
        else
            db_type="MySQL"
        fi
        if [[ "$ver_out" =~ Ver[[:space:]]+([0-9]+\.[0-9]+\.[0-9]+) ]]; then
            db_ver="${BASH_REMATCH[1]}"
        else
            db_ver="?"
        fi
        db_port="$(get_listen_port "$pid" 3306 3306)"
        case "$exe" in
            /Applications/MAMP/*)  db_from="MAMP" ;;
            /Applications/XAMPP/*) db_from="XAMPP" ;;
            /opt/homebrew/*|/usr/local/*) db_from="Homebrew" ;;
            *) db_from="System" ;;
        esac

        DB_TYPES+=("$db_type")
        DB_VERS+=("$db_ver")
        DB_EXES+=("$exe")
        DB_PORTS+=("$db_port")
        DB_FROMS+=("$db_from")
    done < <(ps -axo pid=,command= | awk '$2 ~ /(^|\/)(mysqld|mariadbd)$/ { print $1, $2 }')
}

select_db_server() {
    while true; do
        detect_db_servers
        local count=${#DB_TYPES[@]}
        if (( count == 0 )); then
            log "No running MySQL or MariaDB server was found." "WARN"
            log "Start MAMP/XAMPP or run 'brew services start mysql' / 'brew services start mariadb'." "WARN"
            local ans=""
            read -r -p "Press Enter to check again, or type Q to quit: " ans
            if [ "$(lower "$ans")" = "q" ]; then exit 1; fi
            continue
        fi

        echo ""
        printf '%b  Database servers%b\n' "$C_CYAN" "$C_RESET"
        local i=0
        while (( i < count )); do
            printf '  %b%2d. %-8s %-9s %-10s running on port %s%b\n' \
                "$C_GREEN" $((i+1)) "${DB_TYPES[$i]}" "${DB_VERS[$i]}" "${DB_FROMS[$i]}" "${DB_PORTS[$i]}" "$C_RESET"
            i=$((i+1))
        done
        echo ""

        local c=""
        read -r -p "Choose a server 1-$count [Enter = 1], R to refresh, Q to quit: " c
        c="$(trim "$c")"
        local lc
        lc="$(lower "$c")"
        if [ "$lc" = "q" ]; then exit 1; fi
        if [ "$lc" = "r" ]; then continue; fi
        local n=0
        if [ -z "$c" ]; then
            n=1
        elif [[ "$c" =~ ^[0-9]+$ ]]; then
            n="$c"
        fi
        if (( n < 1 || n > count )); then
            log "Please choose a number from the list, R or Q." "WARN"
            continue
        fi
        SELECTED_DB_IDX=$((n - 1))
        return
    done
}

# ---------- MySQL / PHP Helpers ----------
sql_exec() {
    local query="$1"
    local out rc
    set +e
    if [ -n "$DB_PASS" ]; then
        out="$(MYSQL_PWD="$DB_PASS" "$MYSQL_EXE" --host=127.0.0.1 --port="$DB_PORT" --user="$DB_USER" -N -B -e "$query" 2>&1)"
    else
        out="$("$MYSQL_EXE" --host=127.0.0.1 --port="$DB_PORT" --user="$DB_USER" -N -B -e "$query" 2>&1)"
    fi
    rc=$?
    set -e
    if (( rc != 0 )); then
        log "MySQL error: $out" "ERROR" >&2
        return "$rc"
    fi
    printf '%s' "$out"
}

run_php() {
    local code="$1"
    TMP_PHP="$(mktemp "${TMPDIR:-/tmp}/wps.XXXXXX")"
    printf '%s' "$code" > "$TMP_PHP"
    local out rc
    set +e
    out="$("$PHP_EXE" -d display_errors=1 "$TMP_PHP" 2>&1)"
    rc=$?
    set -e
    rm -f "$TMP_PHP"
    TMP_PHP=""
    if (( rc != 0 )) || [[ ! "$out" =~ WPS_OK:([0-9]+) ]]; then
        log "PHP script failed:" "ERROR"
        printf '%s\n' "$out"
        return 1
    fi
    echo "${BASH_REMATCH[1]}"
}

PHP_BOOT='<?php
$_SERVER["HTTP_HOST"]       = parse_url(getenv("WPS_URL"), PHP_URL_HOST) . (parse_url(getenv("WPS_URL"), PHP_URL_PORT) ? ":" . parse_url(getenv("WPS_URL"), PHP_URL_PORT) : "");
$_SERVER["SERVER_NAME"]     = "localhost";
$_SERVER["SERVER_PROTOCOL"] = "HTTP/1.1";
$_SERVER["REQUEST_METHOD"]  = "GET";
$_SERVER["REQUEST_URI"]     = "/";
'

PHP_INSTALL="$PHP_BOOT"'
define("WP_INSTALLING", true);
define("WP_SITEURL", getenv("WPS_URL"));
define("WP_HOME", getenv("WPS_URL"));
function wp_new_blog_notification() {}
require getenv("WPS_DIR") . "/wp-load.php";
require ABSPATH . "wp-admin/includes/upgrade.php";
if (is_blog_installed()) { fwrite(STDERR, "WordPress is already installed in this database."); exit(1); }
$r = wp_install(getenv("WPS_TITLE"), getenv("WPS_USER"), getenv("WPS_EMAIL"), true, "", wp_slash(getenv("WPS_PASS")));
echo "WPS_OK:" . (int) $r["user_id"];
'

PHP_UPDATE="$PHP_BOOT"'
require getenv("WPS_DIR") . "/wp-load.php";
global $wpdb;
$id    = (int) getenv("WPS_ID");
$login = getenv("WPS_USER");
$pass  = getenv("WPS_PASS");
$user  = get_userdata($id);
if (!$user) { fwrite(STDERR, "Admin user not found."); exit(1); }
if ($login !== "" && $login !== $user->user_login) {
    if (sanitize_user($login, true) !== $login || strlen($login) > 60) { fwrite(STDERR, "Username contains characters that are not allowed."); exit(1); }
    if (username_exists($login)) { fwrite(STDERR, "That username already exists."); exit(1); }
    $ok = $wpdb->update($wpdb->users, array("user_login" => $login, "user_nicename" => sanitize_title($login), "display_name" => $login), array("ID" => $id));
    if ($ok === false) { fwrite(STDERR, "Database update failed."); exit(1); }
    update_user_meta($id, "nickname", $login);
    clean_user_cache($user);
}
if ($pass !== "") { wp_set_password(wp_slash($pass), $id); }
echo "WPS_OK:" . $id;
'

write_wp_config() {
    local dir="$1"
    local db="$2"
    WPS_DIR="$dir" WPS_DB="$db" WPS_DB_USER="$DB_USER" WPS_DB_PASS="$DB_PASS" WPS_DB_PORT="$DB_PORT" "$PHP_EXE" -r '
        $dir  = getenv("WPS_DIR");
        $text = file_get_contents($dir . "/wp-config-sample.php");
        $esc  = function($s) { return str_replace(array("\\", "\x27"), array("\\\\", "\\\x27"), $s); };
        $text = str_replace("database_name_here", getenv("WPS_DB"), $text);
        $text = str_replace("username_here", $esc(getenv("WPS_DB_USER")), $text);
        $text = str_replace("password_here", $esc(getenv("WPS_DB_PASS")), $text);
        $text = str_replace("\x27localhost\x27", "\x27127.0.0.1:" . getenv("WPS_DB_PORT") . "\x27", $text);
        $chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*()-_[]{}<>~+=,.;:/?|";
        $len   = strlen($chars);
        while (strpos($text, "put your unique phrase here") !== false) {
            $salt = "";
            $bytes = random_bytes(64);
            for ($i = 0; $i < 64; $i++) { $salt .= $chars[ord($bytes[$i]) % $len]; }
            $pos = strpos($text, "put your unique phrase here");
            $text = substr_replace($text, $salt, $pos, strlen("put your unique phrase here"));
        }
        file_put_contents($dir . "/wp-config.php", $text);
    '
}

download_file() {
    local url="$1"
    local dest="$2"
    if has_cmd curl; then
        curl -# -fL "$url" -o "$dest"
    elif has_cmd wget; then
        wget -q --show-progress -O "$dest" "$url"
    else
        log "Neither curl nor wget is installed." "ERROR"
        return 1
    fi
}

fetch_text() {
    local url="$1"
    if has_cmd curl; then
        curl -fsSL "$url"
    elif has_cmd wget; then
        wget -qO- "$url"
    else
        return 1
    fi
}

extract_zip() {
    local zip="$1"
    local dest="$2"
    mkdir -p "$dest"
    if has_cmd unzip; then
        unzip -q "$zip" -d "$dest"
    elif has_cmd ditto; then
        ditto -xk "$zip" "$dest"
    elif has_cmd python3; then
        python3 -m zipfile -e "$zip" "$dest"
    else
        log "No zip extractor (unzip/ditto/python3) was found." "ERROR"
        return 1
    fi
}

# ==================== MAIN ====================
echo ""
printf '%b' "$C_GREEN"
cat <<'EOF'
    _   _   _ _____ ___    ____  ____  _____ ____ ____
   / \ | | | |_   _/ _ \  |  _ \|  _ \| ____/ ___/ ___|
  / _ \| | | | | || | | | | |_) | |_) |  _| \___ \___ \
 / ___ \ |_| | | || |_| | |  __/|  _ <| |___ ___) |__) |
/_/   \_\___/  |_| \___/  |_|   |_| \_\_____|____/____/
EOF
printf '%b        Thanks for using AutoPress by devknight07%b\n' "$C_GRAY" "$C_RESET"
printf '%b  ========================================%b\n' "$C_CYAN" "$C_RESET"
printf '%b     WordPress Local Setup (macOS)        %b\n' "$C_CYAN" "$C_RESET"
printf '%b  ========================================%b\n' "$C_CYAN" "$C_RESET"

step 1 "Detecting web and database environment"
select_web_stack
STACK_TYPE="${STACK_TYPES[$SELECTED_STACK_IDX]}"
WEB_ROOT="${STACK_WEBS[$SELECTED_STACK_IDX]}"
HTTP_PORT="${STACK_HTTP_PORTS[$SELECTED_STACK_IDX]}"
PHP_EXE="${STACK_PHPS[$SELECTED_STACK_IDX]}"
log "Found $STACK_TYPE at $WEB_ROOT" "OK"

if [ ! -w "$WEB_ROOT" ]; then
    log "No write permission to $WEB_ROOT. Run with sudo or adjust folder permissions." "ERROR"
    exit 1
fi

step 2 "Choosing the database server"
select_db_server
DB_TYPE="${DB_TYPES[$SELECTED_DB_IDX]}"
DB_VER="${DB_VERS[$SELECTED_DB_IDX]}"
DB_PORT="${DB_PORTS[$SELECTED_DB_IDX]}"
DB_FROM="${DB_FROMS[$SELECTED_DB_IDX]}"
DB_LABEL="$DB_TYPE $DB_VER (port $DB_PORT)"
log "Selected $DB_LABEL, $DB_FROM" "OK"
log "Project folder: $WEB_ROOT (HTTP port $HTTP_PORT, DB port $DB_PORT)" "OK"

if [ -z "$PHP_EXE" ] || [ ! -x "$PHP_EXE" ]; then
    log "php CLI was not found. Install PHP (e.g. 'brew install php')." "ERROR"
    exit 1
fi
PHP_CHECK="$("$PHP_EXE" -r 'echo PHP_VERSION_ID, ",", (int)extension_loaded("mysqli");')"
PHP_VER_ID="${PHP_CHECK%,*}"
PHP_MYSQLI="${PHP_CHECK#*,}"
if (( PHP_VER_ID < 70400 )); then
    log "PHP at $PHP_EXE is older than 7.4. Please update it." "ERROR"
    exit 1
fi
if [ "$PHP_MYSQLI" != "1" ]; then
    log "The mysqli extension is not enabled for $PHP_EXE (check its php.ini)." "ERROR"
    exit 1
fi

DB_DIR="$(dirname "${DB_EXES[$SELECTED_DB_IDX]}")"
MYSQL_EXE=""
for cand in "$DB_DIR/mysql" "$DB_DIR/mariadb" "$(command -v mysql || true)" "$(command -v mariadb || true)"; do
    if [ -n "$cand" ] && [ -x "$cand" ]; then
        MYSQL_EXE="$cand"
        break
    fi
done
if [ -z "$MYSQL_EXE" ]; then
    log "No MySQL or MariaDB client (mysql/mariadb) was found." "ERROR"
    exit 1
fi

DB_USER="root"
DB_PASS=""
if [ "$DB_FROM" = "MAMP" ]; then
    # MAMP defaults to root/root
    if ! sql_exec "SELECT 1" >/dev/null 2>&1; then
        DB_PASS="root"
    fi
fi
while true; do
    if sql_exec "SELECT 1" >/dev/null 2>&1; then
        break
    fi
    log "Cannot log in to $DB_TYPE as '$DB_USER'." "WARN"
    read -r -p "$DB_TYPE username [root] (Q to quit): " u
    if [ "$(lower "$u")" = "q" ]; then exit 1; fi
    DB_USER="${u:-root}"
    read -r -s -p "$DB_TYPE password: " DB_PASS
    echo ""
done
log "$DB_TYPE login OK" "OK"

step 3 "Project name"
bad_chars='[\\/:*?"<>|]'
while true; do
    read -r -p "Enter project name: " NAME
    NAME="$(trim "$NAME")"
    if [ -z "$NAME" ]; then
        log "Name cannot be empty." "WARN"; continue
    fi
    if [[ "$NAME" =~ $bad_chars ]] || [[ "$NAME" == *. ]]; then
        log 'Name cannot contain \ / : * ? " < > | or end with a dot.' "WARN"; continue
    fi
    SLUG="$(lower "$NAME" | sed -E 's/[[:space:]]+/_/g; s/[^a-z0-9_]//g')"
    if [ -z "${SLUG//_/}" ]; then
        log "Name needs at least one English letter or digit." "WARN"; continue
    fi
    SLUG="${SLUG:0:61}"
    DB_NAME="${SLUG}_db"
    TARGET="$WEB_ROOT/$NAME"
    if [ -e "$TARGET" ]; then
        log "Folder already exists: $TARGET. Choose another name." "WARN"; continue
    fi
    if [ -n "$(sql_exec "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$DB_NAME'")" ]; then
        log "Database '$DB_NAME' already exists. Choose another name." "WARN"; continue
    fi
    break
done

if [ "$HTTP_PORT" = "80" ]; then
    HOST_PART="localhost"
else
    HOST_PART="localhost:$HTTP_PORT"
fi
ENC_NAME="$("$PHP_EXE" -r 'echo rawurlencode($argv[1]);' "$NAME")"
SITE_URL="http://$HOST_PART/$ENC_NAME"
log "Folder: $NAME | Database: $DB_NAME | URL: $SITE_URL" "OK"

step 4 "Downloading latest WordPress"
TMP_ZIP="$WEB_ROOT/wordpress-$$-$RANDOM.zip"
download_file "$WP_ZIP_URL" "$TMP_ZIP"
EXPECTED_SHA1="$(fetch_text "${WP_ZIP_URL}.sha1" 2>/dev/null | tr -d '[:space:]' || true)"
if [ -n "$EXPECTED_SHA1" ] && has_cmd shasum; then
    ACTUAL_SHA1="$(shasum -a 1 "$TMP_ZIP" | awk '{print $1}')"
    if [ "$(lower "$ACTUAL_SHA1")" != "$(lower "$EXPECTED_SHA1")" ]; then
        log "Checksum mismatch: the download is corrupted." "ERROR"
        exit 1
    fi
    log "Checksum verified" "OK"
elif [ -z "$EXPECTED_SHA1" ]; then
    log "Could not fetch checksum, skipping verification." "WARN"
fi

step 5 "Extracting, renaming and cleaning up"
TMP_STAGING="$WEB_ROOT/_wps_$$-$RANDOM"
extract_zip "$TMP_ZIP" "$TMP_STAGING"
mv "$TMP_STAGING/wordpress" "$TARGET"
CREATED_DIR="$TARGET"
log "Renamed 'wordpress' to '$NAME'" "OK"
rm -f "$TMP_ZIP" && TMP_ZIP=""
rm -rf "$TMP_STAGING" && TMP_STAGING=""
log "Deleted downloaded zip" "OK"

step 6 "Creating database and wp-config.php"
sql_exec "CREATE DATABASE \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci" >/dev/null
CREATED_DB="$DB_NAME"
log "Database '$DB_NAME' created" "OK"
write_wp_config "$TARGET" "$DB_NAME"
log "wp-config.php written" "OK"

step 7 "Installing WordPress"
export WPS_DIR="$TARGET" WPS_URL="$SITE_URL" WPS_TITLE="$NAME"
export WPS_USER="$ADMIN_USER" WPS_PASS="$ADMIN_PASS" WPS_EMAIL="$ADMIN_EMAIL"
ADMIN_ID="$(run_php "$PHP_INSTALL")"
CREATED_DIR=""
CREATED_DB=""
echo ""
bar "Overall" 100
echo ""
log "WordPress installed successfully" "OK"

# ==================== MENU ====================
CURRENT_USER="$ADMIN_USER"
while true; do
    echo ""
    echo "  ----------------------------------------"
    echo "  Site  : $SITE_URL"
    echo "  DB    : $DB_NAME on $DB_LABEL"
    echo "  Admin : $SITE_URL/wp-admin/"
    echo "  User  : $CURRENT_USER"
    if [ "${WPS_PASS:-}" = "$ADMIN_PASS" ]; then
        echo "  Pass  : $ADMIN_PASS"
    fi
    echo "  ----------------------------------------"
    echo "  1. Open admin in browser"
    echo "  2. Update admin username and password"
    echo "  3. Exit"
    read -r -p "Choose 1-3: " choice
    case "$choice" in
        1)
            if has_cmd open; then
                open "$SITE_URL/wp-admin/" >/dev/null 2>&1 || true
            else
                log "Open in browser: $SITE_URL/wp-admin/" "INFO"
            fi
            ;;
        2)
            read -r -p "New username (Enter to keep '$CURRENT_USER'): " new_user
            new_user="$(trim "$new_user")"
            read -r -s -p "New password (Enter to keep current): " new_pass
            echo ""
            if [ -n "$new_pass" ]; then
                if (( ${#new_pass} < 8 )); then
                    log "Password must be at least 8 characters." "WARN"; continue
                fi
                read -r -s -p "Confirm password: " confirm_pass
                echo ""
                if [ "$new_pass" != "$confirm_pass" ]; then
                    log "Passwords do not match." "WARN"; continue
                fi
            fi
            if [ -z "$new_user" ] && [ -z "$new_pass" ]; then
                log "Nothing to change." "WARN"; continue
            fi
            previous_pass="$WPS_PASS"
            export WPS_ID="$ADMIN_ID" WPS_USER="$new_user" WPS_PASS="$new_pass"
            if run_php "$PHP_UPDATE" >/dev/null; then
                [ -n "$new_user" ] && CURRENT_USER="$new_user"
                [ -z "$new_pass" ] && export WPS_PASS="$previous_pass"
                log "Admin account updated" "OK"
            else
                export WPS_PASS="$previous_pass"
            fi
            ;;
        3)
            exit 0
            ;;
        *)
            log "Please choose 1, 2 or 3." "WARN"
            ;;
    esac
done
