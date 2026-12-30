# AutoPress — Automated Local WordPress Setup Script

[![Windows](https://img.shields.io/badge/Windows-Batch%20%2F%20PowerShell-0078D6?logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNiAxNiIgZmlsbD0id2hpdGUiPjxwYXRoIGQ9Ik0wIDIuMiA2LjggMS4zdjYuMkgwVjIuMnptNy42LTFMMTYgMHY3LjVINy42VjEuMnpNMCA4LjVoNi44djYuMkwwIDEzLjhWOC41em03LjYgMEgxNlYxNmwtOC40LTEuMlY4LjV6Ii8%2BPC9zdmc%2B)](#windows-xampp--wamp--autopress-windowsbat)
[![Linux](https://img.shields.io/badge/Linux-Bash-FCC624?logo=linux&logoColor=white)](#linux-lampp--apache--nginx--autopress-linuxsh)
[![macOS](https://img.shields.io/badge/macOS-Bash%203.2%2B-000000?logo=apple&logoColor=white)](#macos-mamp--xampp--homebrew--autopress-macoscommand)
[![WordPress](https://img.shields.io/badge/WordPress-Latest-21759B?logo=wordpress&logoColor=white)](https://wordpress.org/)
[![PHP](https://img.shields.io/badge/PHP-7.4%2B-777BB4?logo=php&logoColor=white)](#features)
[![Stacks](https://img.shields.io/badge/Stacks-XAMPP%20%7C%20WAMP%20%7C%20MAMP%20%7C%20LAMPP-orange)](#how-to-run)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg)](#license)

**Install WordPress locally in under a minute on Windows (XAMPP / WAMP), Linux (LAMPP / Apache / Nginx), and macOS (MAMP / XAMPP / Homebrew) — with zero manual configuration.**

AutoPress is a lightweight, single-file local WordPress installer. Run one script, pick your running database server, enter a project name, and AutoPress automatically downloads WordPress, verifies the checksum, creates the database, generates `wp-config.php`, and completes the WordPress installation.

---

## Why AutoPress?

Setting up WordPress locally by hand takes multiple repetitive steps. AutoPress automates the entire workflow:

| Step | Manual Setup | With AutoPress |
| --- | --- | --- |
| **Download & Verify** | Visit wordpress.org, download zip, extract | Automatic download + SHA-1 verification |
| **Database** | Open phpMyAdmin / CLI, create DB manually | Auto-creates `<slug>_db` (`utf8mb4`) |
| **Configuration** | Copy `wp-config-sample.php`, edit DB & salts | Auto-generates `wp-config.php` with 64-char salts |
| **Install Wizard** | Fill out 5-minute web install form | Headless `wp_install` via PHP CLI |
| **Total Time** | ~5–10 minutes | **~30–60 seconds** |

---

## Features

- **Auto-detects your local stack** — finds running Apache/Nginx and MySQL/MariaDB servers along with their ports.
- **Zero-config database & `wp-config.php`** — creates a `utf8mb4` database (`<slug>_db`), writes `wp-config.php`, and generates 64-character cryptographic salts.
- **Verified downloads** — downloads `https://wordpress.org/latest.zip` and verifies its SHA-1 checksum before extracting.
- **Headless WordPress install** — runs `wp_install` directly via PHP CLI so you land straight on a working site and `/wp-admin/`.
- **Post-install menu** — open `wp-admin` in your browser or update the admin username/password right from the terminal.
- **Safe rollback** — if anything fails mid-setup, AutoPress cleans up temporary files and offers to drop the half-created database and folder.

---

## How to Run

### Windows (XAMPP / WAMP) — `AutoPress-windows.bat`

![XAMPP](https://img.shields.io/badge/XAMPP-FB7A24?logo=xampp&logoColor=white)
![WampServer](https://img.shields.io/badge/WampServer-D12229?logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNiAxNiIgZmlsbD0id2hpdGUiPjxwYXRoIGQ9Ik0xIDNoMi4ybDIgNy4yTDcuMyA0aDEuNGwyLjEgNi4yTDEyLjggM0gxNWwtMy4yIDEwaC0xLjhMOCA3LjIgNiAxM0g0LjJMMSAzeiIvPjwvc3ZnPg%3D%3D)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxNiAxNiIgZmlsbD0id2hpdGUiPjxwYXRoIGQ9Ik0yIDNsNiA1LTYgNXYtMi4yTDUuNSA4IDIgNS4yVjN6bTYgOGg2djJIOHYtMnoiLz48L3N2Zz4%3D)
![MySQL](https://img.shields.io/badge/MySQL-4479A1?logo=mysql&logoColor=white)
![MariaDB](https://img.shields.io/badge/MariaDB-003545?logo=mariadb&logoColor=white)

1. Start **Apache** and **MySQL/MariaDB** in **XAMPP** or **WampServer**.
2. Double-click `AutoPress-windows.bat` (or run it from Command Prompt / PowerShell):
   ```bat
   AutoPress-windows.bat
   ```

**How it works on Windows:**
- Polyglot Batch + PowerShell script (no external dependencies).
- Scans drives, running processes, and Windows services/registry for **XAMPP** (`htdocs`) and **WAMP** (`www`).
- Detects running `mysqld.exe` / `mariadbd.exe` instances and their listening ports (`3306`, `3307`, etc.).
- Uses the stack's bundled `php.exe` (requires PHP 7.4+ with `mysqli`) and `mysql.exe` / `mariadb.exe`.

---

### Linux (LAMPP / Apache / Nginx) — `AutoPress-linux.sh`

![LAMPP](https://img.shields.io/badge/LAMPP-FB7A24?logo=xampp&logoColor=white)
![Apache](https://img.shields.io/badge/Apache-D22128?logo=apache&logoColor=white)
![Nginx](https://img.shields.io/badge/Nginx-009639?logo=nginx&logoColor=white)
![GNU Bash](https://img.shields.io/badge/GNU%20Bash-4EAA25?logo=gnubash&logoColor=white)
![MariaDB](https://img.shields.io/badge/MariaDB-003545?logo=mariadb&logoColor=white)

1. Start your web server and database (e.g. LAMPP, Apache, Nginx, MySQL, or MariaDB):
   ```bash
   sudo /opt/lampp/lampp start
   # or
   sudo systemctl start apache2 mariadb
   ```
2. Make the script executable and run it:
   ```bash
   chmod +x AutoPress-linux.sh
   ./AutoPress-linux.sh
   ```
   *(Use `sudo ./AutoPress-linux.sh` if your web root such as `/var/www/html` or `/opt/lampp/htdocs` requires root write access.)*

**How it works on Linux:**
- Detects **LAMPP** (`/opt/lampp/htdocs`), system **Apache** (`apache2`/`httpd`), and **Nginx** (`/var/www/html`, `/usr/share/nginx/html`, `/var/www`, `/srv/http`).
- Resolves listening ports via `ss` or `netstat`.
- Detects running `mysqld` / `mariadbd` processes and connects via `mysql` / `mariadb` CLI.
- Downloads with `curl` or `wget`, verifies SHA-1 with `sha1sum`, extracts with `unzip` or `python3`, and opens `wp-admin` with `xdg-open`.

---

### macOS (MAMP / XAMPP / Homebrew) — `AutoPress-macos.command`

![MAMP](https://img.shields.io/badge/MAMP-0B5E91?logo=mamp&logoColor=white)
![XAMPP](https://img.shields.io/badge/XAMPP-FB7A24?logo=xampp&logoColor=white)
![Homebrew](https://img.shields.io/badge/Homebrew-FBB040?logo=homebrew&logoColor=black)
![Bash 3.2+](https://img.shields.io/badge/Bash-3.2%2B-4EAA25?logo=gnubash&logoColor=white)
![macOS](https://img.shields.io/badge/Finder-Double--Click-000000?logo=apple&logoColor=white)

1. Start **MAMP**, **XAMPP**, or your **Homebrew** Apache/Nginx + MySQL/MariaDB services.
2. Make the script executable once:
   ```bash
   chmod +x AutoPress-macos.command
   ```
3. **Double-click `AutoPress-macos.command` in Finder**, or run it in Terminal:
   ```bash
   ./AutoPress-macos.command
   ```

**How it works on macOS:**
- Written for macOS's built-in **Bash 3.2+** (no Homebrew Bash required).
- Detects **MAMP** (`/Applications/MAMP/htdocs`, default port `8888`, including `root`/`root` DB login fallback), **XAMPP** (`/Applications/XAMPP/xamppfiles/htdocs`), **Homebrew** Apache/Nginx (`/opt/homebrew/var/www`, `/usr/local/var/www`), and system Apache (`/Library/WebServer/Documents`).
- Resolves listening ports with `lsof`, verifies SHA-1 with `shasum -a 1`, extracts with `unzip`/`ditto`/`python3`, and opens `wp-admin` using `open`.

---

## Default Settings & Credentials

At the top of each script you can customize the defaults before running:

| Setting | Default Value |
| --- | --- |
| **Admin Username** | `admin` |
| **Admin Password** | `Admin@1234` |
| **Admin Email** | `admin@example.com` |
| **WordPress Source** | `https://wordpress.org/latest.zip` |

You can also change the admin username and password immediately after installation using **option `2`** in the post-install menu.

---

## Setup Flow (7 Steps)

![Step 1](https://img.shields.io/badge/1-Detect%20Stack-blue)
![Step 2](https://img.shields.io/badge/2-Select%20DB-blue)
![Step 3](https://img.shields.io/badge/3-Name%20Project-blue)
![Step 4](https://img.shields.io/badge/4-Download%20WP-blue)
![Step 5](https://img.shields.io/badge/5-Extract-blue)
![Step 6](https://img.shields.io/badge/6-Configure-blue)
![Step 7](https://img.shields.io/badge/7-Install-brightgreen)

1. **Detect stack** — locates your local web server and document root.
2. **Select database** — lists running MySQL/MariaDB servers and verifies login + PHP `mysqli`.
3. **Name project** — validates the folder name, checks for conflicts, and derives `<slug>_db`.
4. **Download WordPress** — fetches `latest.zip` and checks its SHA-1 hash.
5. **Extract & clean** — extracts to the web root and deletes the archive.
6. **Configure** — creates the database and writes `wp-config.php` with fresh salts.
7. **Install** — runs WordPress installation and opens the management menu.

---

## License

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Author: devknight07](https://img.shields.io/badge/Author-devknight07-purple)](https://github.com/devknight07)

This project is licensed under the [MIT License](LICENSE).

---

*Thanks for using AutoPress by devknight07*
