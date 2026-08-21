#!/bin/bash
# ==============================================================================
# API + Web Pentesting Labs — Master Setup Script
# Sets up: crAPI, VAmPI, DVGA, OWASP Juice Shop, WrongSecrets
# Usage:   ./setup_all_labs.sh [install|start|stop|status|clean] [lab_name|all]
# Example: ./setup_all_labs.sh install all
#          ./setup_all_labs.sh start crapi
#          ./setup_all_labs.sh stop all
# ==============================================================================

set -e

LABS_DIR="$HOME/pentest-labs"
LOG() { echo -e "\033[1;32m[+]\033[0m $1"; }
WARN() { echo -e "\033[1;33m[!]\033[0m $1"; }
ERR() { echo -e "\033[1;31m[-]\033[0m $1"; }

check_docker() {
    if ! command -v docker &> /dev/null; then
        ERR "Docker nahi mila. Pehle install karo: https://docs.docker.com/engine/install/"
        exit 1
    fi
    if ! docker info &> /dev/null; then
        ERR "Docker daemon chal nahi raha. 'sudo systemctl start docker' try karo."
        exit 1
    fi
    LOG "Docker OK hai."
}

mkdir -p "$LABS_DIR"

# ------------------------------------------------------------------------
# crAPI — Completely Ridiculous API (OWASP)
# ------------------------------------------------------------------------
install_crapi() {
    LOG "crAPI clone kar raha hoon..."
    # Sirf directory ka hona kaafi nahi — agar pichli baar clone beech mein
    # hi fail/interrupt hua tha, folder ban chuka hoga par andar compose
    # file nahi hogi, aur purana check hamesha "already cloned, skip" bol ke
    # us tooti hui copy ko hamesha ke liye chhod deta tha. Ab actual compose
    # file check karte hain, na ki sirf folder.
    if [ ! -f "$LABS_DIR/crAPI/deploy/docker/docker-compose.yml" ]; then
        rm -rf "$LABS_DIR/crAPI"
        git clone https://github.com/OWASP/crAPI.git "$LABS_DIR/crAPI" 2>/dev/null || \
        git clone https://github.com/traceableai/crAPI.git "$LABS_DIR/crAPI"
    else
        WARN "crAPI already cloned hai, skip."
    fi
}
start_crapi() {
    # docker-compose.yml repo ke root mein nahi, deploy/docker/ ke andar
    # hoti hai — root se compose chalane par "no configuration file
    # provided" error aata hai.
    cd "$LABS_DIR/crAPI/deploy/docker" || { ERR "crAPI clone nahi hai (ya purani/tooti hui copy hai) — pehle install run karo."; return 1; }
    LOG "crAPI containers pull + start ho rahe hain (thoda time lagega, ~2GB+ images)..."
    docker compose pull
    docker compose --compatibility up -d
    LOG "crAPI ready → http://localhost:8888  (mailhog UI: http://localhost:8025)"
}
stop_crapi() { cd "$LABS_DIR/crAPI/deploy/docker" 2>/dev/null && docker compose down; }

# ------------------------------------------------------------------------
# VAmPI — Vulnerable API
# ------------------------------------------------------------------------
install_vampi() {
    LOG "VAmPI clone kar raha hoon..."
    [ -f "$LABS_DIR/VAmPI/Dockerfile" ] || { rm -rf "$LABS_DIR/VAmPI"; git clone https://github.com/erev0s/VAmPI.git "$LABS_DIR/VAmPI"; }
}
start_vampi() {
    cd "$LABS_DIR/VAmPI" || { ERR "VAmPI clone nahi hai."; return 1; }
    LOG "VAmPI build + start ho raha hai..."
    docker build -t vampi .
    docker rm -f vampi_lab 2>/dev/null || true
    # vulnerable=1 env var se intentionally-vulnerable mode on hota hai
    docker run -d --name vampi_lab -p 5000:5000 -e vulnerable=1 vampi
    LOG "VAmPI ready → http://localhost:5000  (Swagger docs: /ui/)"
}
stop_vampi() { docker rm -f vampi_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# DVGA — Damn Vulnerable GraphQL Application
# ------------------------------------------------------------------------
install_dvga() {
    LOG "DVGA clone kar raha hoon..."
    [ -f "$LABS_DIR/DVGA/Dockerfile" ] || { rm -rf "$LABS_DIR/DVGA"; git clone https://github.com/dolevf/Damn-Vulnerable-GraphQL-Application.git "$LABS_DIR/DVGA"; }
}
start_dvga() {
    cd "$LABS_DIR/DVGA" || { ERR "DVGA clone nahi hai."; return 1; }
    LOG "DVGA build + start ho raha hai..."
    docker build -t dvga .
    docker rm -f dvga_lab 2>/dev/null || true
    # DVGA default se container ke andar sirf 127.0.0.1 pe bind hoti hai
    # (khud iske README mein likha hai) — us wajah se docker ka port-forward
    # kaam nahi karta aur browser mein "connection reset" milta hai.
    # WEB_HOST=0.0.0.0 se container ke external interface pe sunta hai.
    docker run -d --name dvga_lab -p 5013:5013 -e WEB_HOST=0.0.0.0 dvga
    LOG "DVGA ready → http://localhost:5013"
}
stop_dvga() { docker rm -f dvga_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# OWASP Juice Shop
# ------------------------------------------------------------------------
start_juiceshop() {
    LOG "Juice Shop pull + start ho raha hai..."
    docker rm -f juiceshop_lab 2>/dev/null || true
    docker run -d --name juiceshop_lab -p 3000:3000 bkimminich/juice-shop
    LOG "Juice Shop ready → http://localhost:3000"
}
stop_juiceshop() { docker rm -f juiceshop_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# WrongSecrets
# ------------------------------------------------------------------------
start_wrongsecrets() {
    LOG "WrongSecrets pull + start ho raha hai..."
    docker rm -f wrongsecrets_lab 2>/dev/null || true
    docker run -d --name wrongsecrets_lab -p 8085:8080 jeroenwillemsen/wrongsecrets:latest-no-vault
    LOG "WrongSecrets ready → http://localhost:8085"
}
stop_wrongsecrets() { docker rm -f wrongsecrets_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# DVWA — Damn Vulnerable Web Application
# ------------------------------------------------------------------------
start_dvwa() {
    LOG "DVWA pull + start ho raha hai..."
    docker rm -f dvwa_lab 2>/dev/null || true
    docker run -d --name dvwa_lab -p 8081:80 vulnerables/web-dvwa
    LOG "DVWA ready → http://localhost:8081  (setup page pe 'Create/Reset DB' click karo, default creds admin/password)"
}
stop_dvwa() { docker rm -f dvwa_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# WebGoat + WebWolf — OWASP's classic modern training app (Java/Spring)
# ------------------------------------------------------------------------
start_webgoat() {
    LOG "WebGoat pull + start ho raha hai..."
    docker rm -f webgoat_lab 2>/dev/null || true
    docker run -d --name webgoat_lab -p 8082:8080 -p 9091:9090 webgoat/webgoat
    LOG "WebGoat ready → http://localhost:8082/WebGoat  (WebWolf: http://localhost:9091/WebWolf)"
}
stop_webgoat() { docker rm -f webgoat_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# NodeGoat — OWASP Node.js modern stack vulnerable app
# ------------------------------------------------------------------------
install_nodegoat() {
    LOG "NodeGoat clone kar raha hoon..."
    [ -f "$LABS_DIR/NodeGoat/docker-compose.yml" ] || { rm -rf "$LABS_DIR/NodeGoat"; git clone https://github.com/OWASP/NodeGoat.git "$LABS_DIR/NodeGoat"; }
}
start_nodegoat() {
    cd "$LABS_DIR/NodeGoat" || { ERR "NodeGoat clone nahi hai, pehle install run karo."; return 1; }
    LOG "NodeGoat containers build + start ho rahe hain..."
    docker compose build
    docker compose up -d
    LOG "NodeGoat ready → http://localhost:4000"
}
stop_nodegoat() { cd "$LABS_DIR/NodeGoat" 2>/dev/null && docker compose down; }


# ------------------------------------------------------------------------
# Mutillidae II — classic OWASP top-10 PHP/MySQL app, still widely used
# ------------------------------------------------------------------------
start_mutillidae() {
    LOG "Mutillidae II pull + start ho raha hai..."
    docker rm -f mutillidae_lab 2>/dev/null || true
    docker run -d --name mutillidae_lab -p 8084:80 citizenstig/nowasp
    LOG "Mutillidae II ready → http://localhost:8084/mutillidae"
}
stop_mutillidae() { docker rm -f mutillidae_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# bWAPP — buggy web application (PHP/MySQL, 100+ vuln categories)
# ------------------------------------------------------------------------
start_bwapp() {
    LOG "bWAPP pull + start ho raha hai..."
    docker rm -f bwapp_lab 2>/dev/null || true
    docker run -d --name bwapp_lab -p 8086:80 raesene/bwapp
    LOG "bWAPP ready → http://localhost:8086/install.php  (pehle install.php khol ke DB setup karo)"
}
stop_bwapp() { docker rm -f bwapp_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# XVWA — Xtreme Vulnerable Web Application
# The upstream s4n7h0/xvwa source repo ships no docker-compose.yml (it
# expects a manual LAMP setup), so cloning it could never actually be
# automated by this script — it always fell through to a "do it by hand"
# warning. Using the long-standing tuxotron/xvwa self-contained image
# instead makes this a real one-command start, same as the other labs.
# ------------------------------------------------------------------------
start_xvwa() {
    LOG "XVWA pull + start ho raha hai..."
    docker rm -f xvwa 2>/dev/null || true
    # tuxotron/xvwa (10+ saal purani image) ko modern Docker ab pull hi
    # nahi karta — wo deprecated "Image Manifest v1/schema1" format mein
    # hai jiska support hata diya gaya hai. brightsec/xvwa same source
    # (tuxotron/xvwa_lamp_container) ka ~1 saal pehle ka modern-format
    # rebuild hai, isliye ye chalti hai.
    docker run -d --name xvwa -p 8087:80 brightsec/xvwa
    LOG "XVWA ready → http://localhost:8087/xvwa  (pehli baar 'Setup / Reset' menu se DB init karo)"
}
stop_xvwa() { docker rm -f xvwa 2>/dev/null || true; }

# ------------------------------------------------------------------------
# RailsGoat — OWASP's Ruby on Rails vulnerable app (NodeGoat ka Rails cousin)
# ------------------------------------------------------------------------
install_railsgoat() {
    LOG "RailsGoat clone kar raha hoon..."
    if [ ! -f "$LABS_DIR/railsgoat/Dockerfile" ] && [ ! -f "$LABS_DIR/railsgoat/docker-compose.yml" ]; then
        rm -rf "$LABS_DIR/railsgoat"
        git clone https://github.com/OWASP/railsgoat.git "$LABS_DIR/railsgoat"
    fi
    # RailsGoat ka apna docker-compose.yml host port 3000 pe publish karta
    # hai — jo Juice Shop bhi use karta hai (dono is script mein hain), toh
    # RailsGoat ka container bind-fail ho ke chup-chaap kabhi properly up
    # nahi hota. Host side ko 3001 pe remap karte hain (container ke andar
    # 3000 hi rehta hai), taaki dono labs sath-sath chal sakein.
    local compose_file="$LABS_DIR/railsgoat/docker-compose.yml"
    if [ -f "$compose_file" ] && grep -q '"3000:3000"' "$compose_file"; then
        sed 's/"3000:3000"/"3001:3000"/' "$compose_file" > "$compose_file.tmp" && mv "$compose_file.tmp" "$compose_file"
    fi
}
start_railsgoat() {
    cd "$LABS_DIR/railsgoat" || { ERR "RailsGoat clone nahi hai, pehle install run karo."; return 1; }
    docker rm -f railsgoat_lab 2>/dev/null || true
    if [ -f docker-compose.yml ]; then
        # Agar pehle (is fix se pehle) clone hui thi, uska docker-compose.yml
        # abhi bhi host port 3000 pe hoga (Juice Shop se conflict) — yahan
        # bhi remap check karte hain taaki purani clone bhi apne aap theek
        # ho jaaye, dobara 'install' chalaye bina.
        if grep -q '"3000:3000"' docker-compose.yml; then
            LOG "RailsGoat compose port ko 3001 pe remap kar raha hoon (Juice Shop se conflict avoid karne ke liye)..."
            sed 's/"3000:3000"/"3001:3000"/' docker-compose.yml > docker-compose.yml.tmp && mv docker-compose.yml.tmp docker-compose.yml
        fi
        LOG "RailsGoat build ho raha hai..."
        if ! docker compose build; then
            ERR "RailsGoat build fail ho gaya — upar ka docker output dekho asli wajah ke liye."
            return 1
        fi
        # RailsGoat ka apna official setup teen steps mein hota hai: build,
        # phir database create+migrate (rails db:setup), phir up. Compose
        # 'up' akele DB kabhi nahi banata — isiliye app boot hote hi DB na
        # milne ki wajah se turant crash ho jaata tha ("start hote hi band").
        LOG "RailsGoat database setup ho raha hai (pehli baar thoda time lagega)..."
        docker compose run --rm web bin/rails db:prepare 2>/dev/null || \
        docker compose run --rm web rails db:setup 2>/dev/null || \
        WARN "DB setup command skip/fail hua (ho sakta hai pehle se ban chuka ho) — aage badh rahe hain."
        LOG "RailsGoat start ho raha hai..."
        if docker compose up -d; then
            LOG "RailsGoat ready → http://localhost:3001"
        else
            ERR "RailsGoat start fail ho gaya — upar ka docker output dekho asli wajah ke liye."
            return 1
        fi
    elif [ -f Dockerfile ]; then
        LOG "RailsGoat build + start ho raha hai (standalone Dockerfile, koi compose file nahi mili)..."
        if docker build -t railsgoat . && docker run -d --name railsgoat_lab -p 3001:3000 railsgoat; then
            LOG "RailsGoat ready → http://localhost:3001"
        else
            ERR "RailsGoat build/start fail ho gaya — upar ka docker output dekho asli wajah ke liye."
            return 1
        fi
    else
        WARN "RailsGoat mein Docker files nahi mile — README check karo manual Ruby/Rails setup ke liye: $LABS_DIR/railsgoat"
        return 1
    fi
}
stop_railsgoat() { cd "$LABS_DIR/railsgoat" 2>/dev/null && docker compose down 2>/dev/null; docker rm -f railsgoat_lab 2>/dev/null || true; }

# ------------------------------------------------------------------------
# Orchestration
# ------------------------------------------------------------------------
ALL_LABS="crapi vampi dvga juiceshop wrongsecrets dvwa webgoat nodegoat mutillidae bwapp xvwa railsgoat"

do_install() {
    install_crapi     || WARN "crAPI install fail hua, agle lab pe badh rahe hain..."
    install_vampi     || WARN "VAmPI install fail hua, agle lab pe badh rahe hain..."
    install_dvga      || WARN "DVGA install fail hua, agle lab pe badh rahe hain..."
    install_nodegoat  || WARN "NodeGoat install fail hua, agle lab pe badh rahe hain..."
    install_railsgoat || WARN "RailsGoat install fail hua, agle lab pe badh rahe hain..."
    LOG "Juice Shop, WrongSecrets, DVWA, WebGoat, Mutillidae, bWAPP, XVWA ko install step ki zaroorat nahi (direct image pull hota hai)."
}

do_start() {
    local lab="$1"
    case "$lab" in
        crapi) start_crapi ;;
        vampi) start_vampi ;;
        dvga) start_dvga ;;
        juiceshop) start_juiceshop ;;
        wrongsecrets) start_wrongsecrets ;;
        dvwa) start_dvwa ;;
        webgoat) start_webgoat ;;
        nodegoat) start_nodegoat ;;
        mutillidae) start_mutillidae ;;
        bwapp) start_bwapp ;;
        xvwa) start_xvwa ;;
        railsgoat) start_railsgoat ;;
        all)
            # IMPORTANT: this script runs under `set -e`. Calling each
            # start_* function bare (without a guard) means the moment ANY
            # one of them fails, the whole script exits right there and
            # every lab after it in this list never even gets attempted —
            # that was the #1 reason "many labs just don't start" when
            # using Engage All. Each call is now guarded so one bad lab
            # can't take the rest down with it.
            local failed=""
            start_crapi        || { WARN "crAPI start fail hua, agle lab pe badh rahe hain..."; failed="$failed crapi"; }
            start_vampi        || { WARN "VAmPI start fail hua, agle lab pe badh rahe hain..."; failed="$failed vampi"; }
            start_dvga         || { WARN "DVGA start fail hua, agle lab pe badh rahe hain..."; failed="$failed dvga"; }
            start_juiceshop    || { WARN "Juice Shop start fail hua, agle lab pe badh rahe hain..."; failed="$failed juiceshop"; }
            start_wrongsecrets || { WARN "WrongSecrets start fail hua, agle lab pe badh rahe hain..."; failed="$failed wrongsecrets"; }
            start_dvwa         || { WARN "DVWA start fail hua, agle lab pe badh rahe hain..."; failed="$failed dvwa"; }
            start_webgoat      || { WARN "WebGoat start fail hua, agle lab pe badh rahe hain..."; failed="$failed webgoat"; }
            start_nodegoat     || { WARN "NodeGoat start fail hua, agle lab pe badh rahe hain..."; failed="$failed nodegoat"; }
            start_mutillidae   || { WARN "Mutillidae II start fail hua, agle lab pe badh rahe hain..."; failed="$failed mutillidae"; }
            start_bwapp        || { WARN "bWAPP start fail hua, agle lab pe badh rahe hain..."; failed="$failed bwapp"; }
            start_xvwa         || { WARN "XVWA start fail hua, agle lab pe badh rahe hain..."; failed="$failed xvwa"; }
            start_railsgoat    || { WARN "RailsGoat start fail hua, agle lab pe badh rahe hain..."; failed="$failed railsgoat"; }
            if [ -n "$failed" ]; then
                ERR "Ye labs start nahi ho paayin:$failed — upar unka docker output dekho asli wajah ke liye."
                return 1
            fi
            ;;
        *) ERR "Unknown lab: $lab" ;;
    esac
}

do_stop() {
    local lab="$1"
    case "$lab" in
        crapi) stop_crapi ;;
        vampi) stop_vampi ;;
        dvga) stop_dvga ;;
        juiceshop) stop_juiceshop ;;
        wrongsecrets) stop_wrongsecrets ;;
        dvwa) stop_dvwa ;;
        webgoat) stop_webgoat ;;
        nodegoat) stop_nodegoat ;;
        mutillidae) stop_mutillidae ;;
        bwapp) stop_bwapp ;;
        xvwa) stop_xvwa ;;
        railsgoat) stop_railsgoat ;;
        all)
            stop_crapi || true; stop_vampi || true; stop_dvga || true; stop_juiceshop || true; stop_wrongsecrets || true
            stop_dvwa || true; stop_webgoat || true; stop_nodegoat || true; stop_mutillidae || true
            stop_bwapp || true; stop_xvwa || true; stop_railsgoat || true
            ;;
        *) ERR "Unknown lab: $lab" ;;
    esac
}

do_status() {
    LOG "Running lab containers:"
    docker ps --filter "name=vampi_lab" --filter "name=dvga_lab" \
              --filter "name=juiceshop_lab" --filter "name=wrongsecrets_lab" \
              --filter "name=dvwa_lab" --filter "name=webgoat_lab" \
              --filter "name=mutillidae_lab" \
              --filter "name=bwapp_lab" --filter "name=xvwa" \
              --filter "name=railsgoat" \
              --filter "name=crapi" --filter "name=nodegoat" \
              --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
}

do_clean() {
    WARN "Sab lab containers aur cloned repos delete honge. Confirm? (y/N)"
    read -r ans
    if [[ "$ans" == "y" || "$ans" == "Y" ]]; then
        do_stop all
        rm -rf "$LABS_DIR"
        LOG "Clean ho gaya."
    else
        LOG "Cancelled."
    fi
}

# ------------------------------------------------------------------------
# Main
# ------------------------------------------------------------------------
ACTION="${1:-help}"
TARGET="${2:-all}"

check_docker

case "$ACTION" in
    install) do_install ;;
    start) do_start "$TARGET" ;;
    stop) do_stop "$TARGET" ;;
    status) do_status ;;
    clean) do_clean ;;
    *)
        echo "Usage: $0 [install|start|stop|status|clean] [lab_name|all]"
        echo "Labs available: $ALL_LABS"
        echo ""
        echo "Examples:"
        echo "  $0 install all       # clone/prep sab labs"
        echo "  $0 start all         # sab labs start karo"
        echo "  $0 start crapi       # sirf crAPI start karo"
        echo "  $0 status            # kya-kya chal raha hai dekho"
        echo "  $0 stop all          # sab band karo"
        echo "  $0 clean             # sab delete karo"
        ;;
esac
