<# : batch launcher (cmd runs this part, PowerShell treats it as a comment)
@echo off
setlocal
title WordPress Local Setup
set "WPS_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex ([IO.File]::ReadAllText($env:WPS_SELF))"
set "RC=%errorlevel%"
if not "%RC%"=="0" (echo. & pause)
exit /b %RC%
#>

# ==================== SETTINGS ====================
$AdminUser  = 'admin'
$AdminPass  = 'Admin@1234'
$AdminEmail = 'admin@example.com'
$WpZipUrl   = 'https://wordpress.org/latest.zip'
# ==================================================

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$LogFile = Join-Path $env:TEMP ('wp-setup-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
$TotalSteps = 7

function Log($msg, $level = 'INFO') {
    $line = '[{0:HH:mm:ss}] [{1,-5}] {2}' -f (Get-Date), $level, $msg
    $color = @{ INFO = 'Gray'; OK = 'Green'; WARN = 'Yellow'; ERROR = 'Red' }[$level]
    Write-Host $line -ForegroundColor $color
    Add-Content -LiteralPath $LogFile -Value $line
}

function Bar($label, [int]$pct) {
    $pct = [Math]::Max(0, [Math]::Min(100, $pct))
    $fill = [int][Math]::Floor($pct * 30 / 100)
    Write-Host ("`r  {0,-12} [{1}{2}] {3,3}%" -f $label, ('#' * $fill), ('-' * (30 - $fill)), $pct) -NoNewline -ForegroundColor Cyan
}

function Step($n, $title) {
    Write-Host ''
    Bar 'Overall' ([int](($n - 1) * 100 / $TotalSteps)); Write-Host ''
    Log "STEP $n/$TotalSteps - $title"
}

# ---------- Server detection ----------
function Get-ServerProcesses {
    $list = @()
    $names = "Name='httpd.exe' OR Name='mysqld.exe' OR Name='mariadbd.exe'"
    foreach ($p in @(Get-CimInstance Win32_Process -Filter $names -ErrorAction SilentlyContinue)) {
        if ($p.ExecutablePath) { $list += [pscustomobject]@{ Exe = $p.ExecutablePath; Id = [int]$p.ProcessId } }
    }
    # Services (WAMP): the path is readable even without admin rights
    foreach ($s in @(Get-CimInstance Win32_Service -Filter "State='Running'" -ErrorAction SilentlyContinue)) {
        if ($s.PathName -match '^\s*"?(.*?\\(httpd|mysqld|mariadbd)\.exe)') {
            $list += [pscustomobject]@{ Exe = $Matches[1]; Id = [int]$s.ProcessId }
        }
    }
    return $list
}

function Find-Stacks {
    $roots = @()
    foreach ($d in (Get-PSDrive -PSProvider FileSystem)) {
        foreach ($n in 'xampp', 'wamp64', 'wamp', 'wampp') { $roots += (Join-Path $d.Root $n) }
    }
    # Custom install folders: derive them from running processes
    foreach ($p in (Get-ServerProcesses)) {
        if ($p.Exe -match '^(.*)\\apache\\bin\\httpd\.exe$') { $roots += $Matches[1] }
        if ($p.Exe -match '^(.*)\\bin\\apache\\[^\\]+\\bin\\httpd\.exe$') { $roots += $Matches[1] }
    }
    # Custom install folders: registry
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    foreach ($r in @(Get-ItemProperty $keys -ErrorAction SilentlyContinue)) {
        if ($r.DisplayName -match 'xampp|wamp' -and $r.InstallLocation) { $roots += $r.InstallLocation.Trim('"') }
    }

    $found = @(); $seen = @{}
    foreach ($root in $roots) {
        $root = $root.TrimEnd('\')
        if (-not $root -or $seen[$root.ToLower()] -or -not (Test-Path -LiteralPath $root)) { continue }
        $seen[$root.ToLower()] = $true
        if (Test-Path -LiteralPath "$root\apache\bin\httpd.exe") {
            $found += [pscustomobject]@{ Type = 'XAMPP'; Root = $root; Web = "$root\htdocs" }
        } elseif ((Test-Path -LiteralPath "$root\wampmanager.exe") -and (Test-Path -LiteralPath "$root\bin\apache")) {
            $found += [pscustomobject]@{ Type = 'WAMP'; Root = $root; Web = "$root\www" }
        }
    }
    return $found
}

function Get-ListenPort($ids, $preferred, $fallback) {
    $ports = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $ids -contains [int]$_.OwningProcess } |
        Select-Object -ExpandProperty LocalPort | Sort-Object -Unique)
    if ($ports -contains $preferred) { return $preferred }
    $other = @($ports | Where-Object { $_ -ne 443 -and $_ -ne 33060 })
    if ($other.Count) { return $other[0] }
    return $fallback
}

function Get-DbVersion($exe) {
    $ErrorActionPreference = 'Continue'
    $v = try { "$(& $exe --version 2>&1)" } catch { '' }
    # XAMPP keeps MariaDB in its "mysql" folder, so ask the server itself
    $type = if ($v -match 'MariaDB' -or $exe -match 'mariadb') { 'MariaDB' } else { 'MySQL' }
    $ver = if ($v -match 'Ver\s+(\d+\.\d+\.\d+)') { $Matches[1] } else { '?' }
    return @{ Type = $type; Version = $ver }
}

# Every MySQL / MariaDB server on this PC: running processes, Windows services and stack folders
function Get-DbServers($stacks) {
    $services = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.PathName -match '^\s*"?(.*?[\\/](mysqld|mariadbd))(\.exe)?(?=["\s]|$)') {
            [pscustomobject]@{ Exe = ($Matches[1] + '.exe').Replace('/', '\'); Name = $_.Name }
        }
    })
    $inStacks = @(foreach ($s in $stacks) {
        foreach ($p in 'mysql\bin', 'bin\mysql\*\bin', 'bin\mariadb\*\bin') {
            Get-ChildItem -Path "$($s.Root)\$p\mysqld.exe", "$($s.Root)\$p\mariadbd.exe" -ErrorAction SilentlyContinue |
                ForEach-Object { $_.FullName }
        }
    })

    function New-Entry($exe, $port) {
        $v = Get-DbVersion $exe
        $owner = $stacks | Where-Object { $exe.StartsWith($_.Root + '\', [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
        [pscustomobject]@{
            Type = $v.Type; Version = $v.Version; Exe = $exe; Port = $port; Running = [bool]$port
            From = if ($owner) { $owner.Type } else { 'Standalone' }
            Service = (@($services | Where-Object { $_.Exe -eq $exe } | ForEach-Object { $_.Name }) -join ', ')
        }
    }

    $seen = @{}
    $running = @(Get-ServerProcesses | Where-Object { $_.Exe -notlike '*httpd.exe' } | Group-Object { $_.Exe.Replace('/', '\') })
    foreach ($g in $running) {
        $seen[($g.Name -replace '\\[^\\]+$', '')] = $true
        # one entry per listening port, so two instances of the same program both show
        $ports = @($g.Group.Id | Sort-Object -Unique | ForEach-Object { Get-ListenPort @($_) 3306 0 } |
            Where-Object { $_ } | Sort-Object -Unique)
        if (-not $ports.Count) { $ports = @(3306) }
        foreach ($port in $ports) { New-Entry $g.Name $port }
    }
    foreach ($exe in @(@($services | ForEach-Object { $_.Exe }) + $inStacks)) {
        $dir = $exe -replace '\\[^\\]+$', ''
        if ($seen[$dir] -or -not (Test-Path -LiteralPath $exe)) { continue }
        $seen[$dir] = $true
        New-Entry $exe $null
    }
}

function Select-DbServer($stacks) {
    while ($true) {
        $list = @(Get-DbServers $stacks | Sort-Object @{ e = 'Running'; Descending = $true },
            @{ e = 'Type'; Descending = $true }, @{ e = { $_.Version -as [version] }; Descending = $true })
        if (-not $list.Count) {
            Log 'No MySQL or MariaDB server was found on this PC.' 'WARN'
            if ((Read-Host 'Press Enter to check again, or type Q to quit') -eq 'q') { exit 1 }
            continue
        }

        Write-Host ''
        Write-Host '  Database servers' -ForegroundColor Cyan
        for ($k = 0; $k -lt $list.Count; $k++) {
            $d = $list[$k]
            $state = if ($d.Running) { "running on port $($d.Port)" } else { 'STOPPED' }
            if (-not $d.Running -and $d.Service) { $state += " (service: $($d.Service))" }
            $color = if ($d.Running) { 'Green' } else { 'DarkGray' }
            Write-Host ('  {0,2}. {1,-8} {2,-9} {3,-11} {4}' -f ($k + 1), $d.Type, $d.Version, $d.From, $state) -ForegroundColor $color
        }
        Write-Host ''

        # running servers are sorted first, so 1 is the default when anything is running
        $hint = if ($list[0].Running) { ' [Enter = 1]' } else { '' }
        $c = "$(Read-Host "Choose a server 1-$($list.Count)$hint, R to refresh, Q to quit")".Trim()
        if ($c -eq 'q') { exit 1 }
        if ($c -eq 'r') { continue }
        $n = if ($c) { $c -as [int] } elseif ($hint) { 1 } else { 0 }
        if ($n -lt 1 -or $n -gt $list.Count) { Log 'Please choose a number from the list, R or Q.' 'WARN'; continue }
        if (-not $list[$n - 1].Running) { Log 'That server is stopped. Start it, then press R.' 'WARN'; continue }
        return $list[$n - 1]
    }
}

# Which XAMPP / WAMP serves the site (its Apache must be running)
function Select-WebStack($stacks) {
    while ($true) {
        $procs = @(Get-ServerProcesses | Where-Object { $_.Exe -like '*\httpd.exe' })
        $ready = @()
        foreach ($s in $stacks) {
            $web = @($procs | Where-Object { $_.Exe.StartsWith($s.Root + '\', [StringComparison]::OrdinalIgnoreCase) })
            $state = if ($web.Count) { 'running' } else { 'STOPPED' }
            Log "$($s.Type) ($($s.Root)): Apache $state"
            if ($web.Count) { $ready += [pscustomobject]@{ Stack = $s; HttpPort = (Get-ListenPort @($web.Id) 80 80) } }
        }
        if ($ready.Count -eq 1) { return $ready[0] }
        if ($ready.Count) {
            for ($k = 0; $k -lt $ready.Count; $k++) { Write-Host "  $($k+1). $($ready[$k].Stack.Type)  ($($ready[$k].Stack.Root))" }
            do { $c = (Read-Host 'Which web server do you want to use?') -as [int] } while ($c -lt 1 -or $c -gt $ready.Count)
            return $ready[$c - 1]
        }
        Log 'Apache is not running. Start it from the XAMPP Control Panel / WampServer tray icon.' 'WARN'
        if ((Read-Host 'Press Enter to check again, or type Q to quit') -eq 'q') { exit 1 }
    }
}

function Find-Php($stack) {
    if ($stack.Type -eq 'XAMPP') { $c = @("$($stack.Root)\php\php.exe") }
    else {
        $c = @(Get-ChildItem -LiteralPath "$($stack.Root)\bin\php" -Directory -ErrorAction SilentlyContinue |
            Sort-Object { if ($_.Name -match '(\d+\.\d+\.\d+)') { [version]$Matches[1] } else { [version]'0.0' } } -Descending |
            ForEach-Object { Join-Path $_.FullName 'php.exe' })
    }
    foreach ($exe in $c) { if (Test-Path -LiteralPath $exe) { return $exe } }
    throw "php.exe was not found inside $($stack.Root)"
}

# ---------- MySQL / PHP helpers ----------
function Sql($query) {
    $ErrorActionPreference = 'Continue'
    $env:MYSQL_PWD = $script:DbPass
    $out = & $script:MysqlExe --host=127.0.0.1 "--port=$($script:DbPort)" "--user=$($script:DbUser)" -N -B -e $query 2>&1
    $code = $LASTEXITCODE
    Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue
    if ($code -ne 0) { throw ('MySQL: ' + ($out -join ' ')) }
    return $out
}

function Run-Php($code) {
    $ErrorActionPreference = 'Continue'
    $tmp = Join-Path $env:TEMP ('wps-' + [guid]::NewGuid().ToString('N') + '.php')
    [IO.File]::WriteAllText($tmp, $code, (New-Object Text.UTF8Encoding($false)))
    try {
        $out = & $script:PhpExe -d display_errors=1 $tmp 2>&1
        $exit = $LASTEXITCODE
    } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    $text = ($out | ForEach-Object { "$_" }) -join "`n"
    if ($exit -ne 0 -or $text -notmatch 'WPS_OK:(\d+)') { throw "PHP script failed:`n$text" }
    return [int]$Matches[1]
}

$PhpBoot = @'
<?php
$_SERVER['HTTP_HOST']       = parse_url(getenv('WPS_URL'), PHP_URL_HOST) . (parse_url(getenv('WPS_URL'), PHP_URL_PORT) ? ':' . parse_url(getenv('WPS_URL'), PHP_URL_PORT) : '');
$_SERVER['SERVER_NAME']     = 'localhost';
$_SERVER['SERVER_PROTOCOL'] = 'HTTP/1.1';
$_SERVER['REQUEST_METHOD']  = 'GET';
$_SERVER['REQUEST_URI']     = '/';
'@

$PhpInstall = $PhpBoot + @'

define('WP_INSTALLING', true);
define('WP_SITEURL', getenv('WPS_URL'));
define('WP_HOME', getenv('WPS_URL'));
function wp_new_blog_notification() {}   // no e-mail on localhost
require getenv('WPS_DIR') . '/wp-load.php';
require ABSPATH . 'wp-admin/includes/upgrade.php';
if (is_blog_installed()) { fwrite(STDERR, 'WordPress is already installed in this database.'); exit(1); }
$r = wp_install(getenv('WPS_TITLE'), getenv('WPS_USER'), getenv('WPS_EMAIL'), true, '', wp_slash(getenv('WPS_PASS')));
echo 'WPS_OK:' . (int) $r['user_id'];
'@

$PhpUpdate = $PhpBoot + @'

require getenv('WPS_DIR') . '/wp-load.php';
global $wpdb;
$id    = (int) getenv('WPS_ID');
$login = getenv('WPS_USER');
$pass  = getenv('WPS_PASS');
$user  = get_userdata($id);
if (!$user) { fwrite(STDERR, 'Admin user not found.'); exit(1); }
if ($login !== '' && $login !== $user->user_login) {
    if (sanitize_user($login, true) !== $login || strlen($login) > 60) { fwrite(STDERR, 'Username contains characters that are not allowed.'); exit(1); }
    if (username_exists($login)) { fwrite(STDERR, 'That username already exists.'); exit(1); }
    $ok = $wpdb->update($wpdb->users, array('user_login' => $login, 'user_nicename' => sanitize_title($login), 'display_name' => $login), array('ID' => $id));
    if ($ok === false) { fwrite(STDERR, 'Database update failed.'); exit(1); }
    update_user_meta($id, 'nickname', $login);
    clean_user_cache($user);
}
if ($pass !== '') { wp_set_password(wp_slash($pass), $id); }
echo 'WPS_OK:' . $id;
'@

# ---------- Download / extract ----------
function Download-File($url, $dest) {
    $req = [Net.HttpWebRequest]::Create($url)
    $req.UserAgent = 'wp-local-setup'
    $res = $req.GetResponse()
    $total = $res.ContentLength
    $in = $res.GetResponseStream()
    $out = [IO.File]::Create($dest)
    try {
        $buf = New-Object byte[] 65536; $done = 0; $last = -1
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $n); $done += $n
            if ($total -gt 0) {
                $pct = [int][Math]::Floor($done * 100 / $total)
                if ($pct -ne $last) { Bar 'Downloading' $pct; $last = $pct }
            }
        }
        if ($total -gt 0 -and $done -ne $total) { throw 'Download was interrupted.' }
    } finally { $out.Close(); $in.Close(); $res.Close() }
    Write-Host ''
}

function Expand-WithProgress($zip, $dest) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $count = $archive.Entries.Count; $i = 0; $last = -1
        foreach ($e in $archive.Entries) {
            $i++
            $path = [IO.Path]::Combine($dest, $e.FullName.Replace('/', [IO.Path]::DirectorySeparatorChar))
            if ($e.FullName.EndsWith('/')) { [void][IO.Directory]::CreateDirectory($path) }
            else {
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
                [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $path, $true)
            }
            $pct = [int][Math]::Floor($i * 100 / $count)
            if ($pct -ne $last) { Bar 'Extracting' $pct; $last = $pct }
        }
    } finally { $archive.Dispose() }
    Write-Host ''
}

function New-Salt {
    $chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*()-_[]{}<>~+=,.;:/?|'
    $bytes = New-Object byte[] 64
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}

function Php-Escape($s) { $s.Replace('\', '\\').Replace("'", "\'") }

function Write-WpConfig($dir, $db) {
    $text = [IO.File]::ReadAllText((Join-Path $dir 'wp-config-sample.php'))
    $text = $text.Replace('database_name_here', $db)
    $text = $text.Replace('username_here', (Php-Escape $script:DbUser))
    $text = $text.Replace('password_here', (Php-Escape $script:DbPass))
    $text = $text.Replace("'localhost'", "'127.0.0.1:$($script:DbPort)'")
    $rx = [regex]'put your unique phrase here'
    while ($rx.IsMatch($text)) {
        $salt = New-Salt
        $text = $rx.Replace($text, [Text.RegularExpressions.MatchEvaluator] { param($m) $salt }, 1)
    }
    [IO.File]::WriteAllText((Join-Path $dir 'wp-config.php'), $text, (New-Object Text.UTF8Encoding($false)))
}

function Read-Secret($prompt) {
    $s = Read-Host $prompt -AsSecureString
    (New-Object Net.NetworkCredential('', $s)).Password
}

# ==================== MAIN ====================
$createdDir = $null; $createdDb = $null; $zip = $null; $staging = $null
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    Write-Host ''
    Write-Host @'
    _   _   _ _____ ___    ____  ____  _____ ____ ____
   / \ | | | |_   _/ _ \  |  _ \|  _ \| ____/ ___/ ___|
  / _ \| | | | | || | | | | |_) | |_) |  _| \___ \___ \
 / ___ \ |_| | | || |_| | |  __/|  _ <| |___ ___) |__) |
/_/   \_\___/  |_| \___/  |_|   |_| \_\_____|____/____/
'@ -ForegroundColor Green
    Write-Host '        Thanks for using AutoPress by devknight07' -ForegroundColor Gray
    Write-Host ''
    Write-Host '  ========================================' -ForegroundColor Cyan
    Write-Host '     WordPress Local Setup (XAMPP/WAMP)'     -ForegroundColor Cyan
    Write-Host '  ========================================' -ForegroundColor Cyan

    Step 1 'Detecting XAMPP / WAMP'
    $stacks = @(Find-Stacks)
    if (-not $stacks.Count) {
        Log 'Neither XAMPP nor WAMP is installed on this machine.' 'ERROR'
        Log 'Install XAMPP (apachefriends.org) or WampServer (wampserver.com), then run this again.' 'WARN'
        exit 1
    }
    foreach ($s in $stacks) { Log "Found $($s.Type) at $($s.Root)" 'OK' }

    Step 2 'Choosing the web server and database server'
    $webSel = Select-WebStack $stacks
    $stack = $webSel.Stack
    $sel = Select-DbServer $stacks
    $info = @{ HttpPort = $webSel.HttpPort; DbPort = $sel.Port }
    $dbLabel = "$($sel.Type) $($sel.Version) (port $($sel.Port))"
    Log "Selected $dbLabel, $($sel.From)" 'OK'
    $web = $stack.Web
    if (-not (Test-Path -LiteralPath $web)) { throw "Project folder not found: $web" }
    Log "Project folder: $web (HTTP port $($info.HttpPort), DB port $($info.DbPort))" 'OK'

    $PhpExe = Find-Php $stack
    $phpCheck = & $PhpExe -r "echo PHP_VERSION_ID, ',', (int)extension_loaded('mysqli');"
    $parts = "$phpCheck".Split(',')
    if ([int]$parts[0] -lt 70400) { throw "PHP at $PhpExe is older than 7.4. Please update it." }
    if ($parts[-1] -ne '1') { throw "The mysqli extension is not enabled for $PhpExe (check its php.ini)." }

    # mysql client: the chosen server's own folder first, then any other server's
    $MysqlExe = @($sel) + @(Get-DbServers $stacks) | ForEach-Object {
        $dir = $_.Exe -replace '\\[^\\]+$', ''
        "$dir\mysql.exe"; "$dir\mariadb.exe"
    } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $MysqlExe) { throw 'No MySQL or MariaDB client (mysql.exe) was found.' }
    $DbPort = $info.DbPort; $DbUser = 'root'; $DbPass = ''
    while ($true) {
        try { Sql 'SELECT 1' | Out-Null; break }
        catch {
            Log "Cannot log in to $($sel.Type) as '$DbUser'. $($_.Exception.Message)" 'WARN'
            $u = Read-Host "$($sel.Type) username [root] (Q to quit)"
            if ($u -eq 'q') { exit 1 }
            $DbUser = if ($u) { $u } else { 'root' }
            $DbPass = Read-Secret "$($sel.Type) password"
        }
    }
    Log "$($sel.Type) login OK" 'OK'

    Step 3 'Project name'
    while ($true) {
        $name = "$(Read-Host 'Enter project name')".Trim()
        if (-not $name) { Log 'Name cannot be empty.' 'WARN'; continue }
        if ($name -match '[\\/:*?"<>|]' -or $name.EndsWith('.')) { Log 'Name cannot contain \ / : * ? " < > | or end with a dot.' 'WARN'; continue }
        $slug = ($name.ToLower() -replace '\s+', '_') -replace '[^a-z0-9_]', ''
        if (-not ($slug -replace '_', '')) { Log 'Name needs at least one English letter or digit.' 'WARN'; continue }
        if ($slug.Length -gt 61) { $slug = $slug.Substring(0, 61) }
        $db = "${slug}_db"
        $target = Join-Path $web $name
        if (Test-Path -LiteralPath $target) { Log "Folder already exists: $target. Choose another name." 'WARN'; continue }
        if (Sql "SELECT SCHEMA_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$db'") {
            Log "Database '$db' already exists. Choose another name." 'WARN'; continue
        }
        break
    }
    $hostPart = if ($info.HttpPort -eq 80) { 'localhost' } else { "localhost:$($info.HttpPort)" }
    $siteUrl = "http://$hostPart/$([uri]::EscapeDataString($name))"
    Log "Folder: $name | Database: $db | URL: $siteUrl" 'OK'

    Step 4 'Downloading latest WordPress'
    $zip = Join-Path $web ('wordpress-' + [guid]::NewGuid().ToString('N') + '.zip')
    Download-File $WpZipUrl $zip
    $expected = $null
    try { $expected = (New-Object Net.WebClient).DownloadString("$WpZipUrl.sha1").Trim() }
    catch { Log 'Could not fetch checksum, skipping verification.' 'WARN' }
    if ($expected) {
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA1).Hash -ne $expected) { throw 'Checksum mismatch: the download is corrupted.' }
        Log 'Checksum verified' 'OK'
    }

    Step 5 'Extracting, renaming and cleaning up'
    $staging = Join-Path $web ('_wps_' + [guid]::NewGuid().ToString('N'))
    Expand-WithProgress $zip $staging
    [IO.Directory]::Move((Join-Path $staging 'wordpress'), $target)
    $createdDir = $target
    Log "Renamed 'wordpress' to '$name'" 'OK'
    Remove-Item -LiteralPath $zip -Force; Remove-Item -LiteralPath $staging -Recurse -Force
    Log 'Deleted downloaded zip' 'OK'

    Step 6 'Creating database and wp-config.php'
    Sql ('CREATE DATABASE `{0}` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci' -f $db) | Out-Null
    $createdDb = $db
    Log "Database '$db' created" 'OK'
    Write-WpConfig $target $db
    Log 'wp-config.php written' 'OK'

    Step 7 'Installing WordPress'
    $env:WPS_DIR = $target; $env:WPS_URL = $siteUrl; $env:WPS_TITLE = $name
    $env:WPS_USER = $AdminUser; $env:WPS_PASS = $AdminPass; $env:WPS_EMAIL = $AdminEmail
    $adminId = Run-Php $PhpInstall
    $createdDir = $null; $createdDb = $null   # success: nothing to roll back
    Write-Host ''
    Bar 'Overall' 100; Write-Host ''
    Log 'WordPress installed successfully' 'OK'
}
catch {
    Write-Host ''
    Log $_.Exception.Message 'ERROR'
    if ($_.Exception.Message -match 'denied') { Log 'Try right-clicking the file and choosing "Run as administrator".' 'WARN' }
    if ($createdDir -or $createdDb) {
        if ((Read-Host 'Remove the half-created project folder and database? (y/N)') -eq 'y') {
            if ($createdDb)  { Sql ('DROP DATABASE `{0}`' -f $createdDb) | Out-Null; Log "Dropped $createdDb" }
            if ($createdDir) { Remove-Item -LiteralPath $createdDir -Recurse -Force; Log "Removed $createdDir" }
        }
    }
    Log "Full log: $LogFile"
    exit 1
}
finally {
    if ($zip -and (Test-Path -LiteralPath $zip)) { Remove-Item -LiteralPath $zip -Force }
    if ($staging -and (Test-Path -LiteralPath $staging)) { Remove-Item -LiteralPath $staging -Recurse -Force }
}

# ==================== MENU ====================
$currentUser = $AdminUser
while ($true) {
    Write-Host ''
    Write-Host '  ----------------------------------------'
    Write-Host "  Site  : $siteUrl"
    Write-Host "  DB    : $db on $dbLabel"
    Write-Host "  Admin : $siteUrl/wp-admin/"
    Write-Host "  User  : $currentUser"
    if ($env:WPS_PASS -eq $AdminPass) { Write-Host "  Pass  : $AdminPass" }
    Write-Host '  ----------------------------------------'
    Write-Host '  1. Open admin in browser'
    Write-Host '  2. Update admin username and password'
    Write-Host '  3. Exit'
    switch (Read-Host 'Choose 1-3') {
        '1' { Start-Process "$siteUrl/wp-admin/" }
        '2' {
            $newUser = "$(Read-Host "New username (Enter to keep '$currentUser')")".Trim()
            $newPass = Read-Secret 'New password (Enter to keep current)'
            if ($newPass) {
                if ($newPass.Length -lt 8) { Log 'Password must be at least 8 characters.' 'WARN'; continue }
                if ($newPass -cne (Read-Secret 'Confirm password')) { Log 'Passwords do not match.' 'WARN'; continue }
            }
            if (-not $newUser -and -not $newPass) { Log 'Nothing to change.' 'WARN'; continue }
            try {
                $env:WPS_ID = "$adminId"; $env:WPS_USER = $newUser
                $previous = $env:WPS_PASS
                $env:WPS_PASS = $newPass
                Run-Php $PhpUpdate | Out-Null
                if ($newUser) { $currentUser = $newUser }
                if (-not $newPass) { $env:WPS_PASS = $previous }
                Log 'Admin account updated' 'OK'
            } catch { $env:WPS_PASS = $previous; Log $_.Exception.Message 'ERROR' }
        }
        '3' { exit 0 }
        default { Log 'Please choose 1, 2 or 3.' 'WARN' }
    }
}