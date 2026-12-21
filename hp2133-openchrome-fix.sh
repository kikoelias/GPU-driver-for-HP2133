#!/usr/bin/env bash
#
# hp2133-openchrome-fix.sh
#
# Corrige o vídeo do HP 2133 Mini-Note (VIA Chrome9 / VN896, PCI 1106:3371)
# com painel de 1024x600 no Debian 12 (i386). O script recompila o driver
# openchrome 0.6.0 do próprio Debian com um patch local de duas linhas e o
# instala em /usr/local, sem alterar o pacote original.
#
# LEIA O README.md ANTES DE USAR. Testado em uma única máquina.
#
# Autoria: escrito pelo Claude (assistente de IA da Anthropic) em uma sessão de
# depuração com o dono do netbook, que fez todos os testes no hardware real.
# O fluxo completo do "install" ainda não foi validado de ponta a ponta em uma
# instalação limpa. Revise o código antes de rodar: ele usa sudo e altera /etc.
#
# Uso:
#   ./hp2133-openchrome-fix.sh check        diagnóstico (não altera nada)
#   ./hp2133-openchrome-fix.sh install      compila e instala o driver corrigido
#   ./hp2133-openchrome-fix.sh uninstall    desfaz o que o "install" fez
#
# Opções:
#   -y, --yes   não fazer perguntas (exceto a confirmação do painel 1024x600)
#   --force     ignorar a checagem da placa de vídeo (1106:3371)

set -u
set -o pipefail

MARK="# criado por hp2133-openchrome-fix.sh"
WORKDIR="${WORKDIR:-$HOME/openchrome-hp2133}"
DRV_DIR="/usr/local/lib/xorg/modules/drivers"
CONF_DIR="/etc/X11/xorg.conf.d"
MODPATH_CONF="$CONF_DIR/10-hp2133-modulepath.conf"
DEVICE_CONF="$CONF_DIR/20-hp2133-openchrome.conf"
BLACKLIST_CONF="/etc/modprobe.d/hp2133-blacklist-viafb.conf"
SRC_LIST="/etc/apt/sources.list.d/hp2133-src.list"
BAK=".bak-hp2133"
ASSUME_YES=0
FORCE=0
CMD=""

if [ -t 1 ]; then
    B=$'\033[1;34m'; Y=$'\033[1;33m'; R=$'\033[1;31m'; N=$'\033[0m'
else
    B=""; Y=""; R=""; N=""
fi
msg()  { printf '%s==>%s %s\n' "$B" "$N" "$*"; }
warn() { printf '%saviso:%s %s\n' "$Y" "$N" "$*" >&2; }
die()  { printf '%serro:%s %s\n' "$R" "$N" "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Uso: hp2133-openchrome-fix.sh {check|install|uninstall} [-y] [--force]

  check       diagnóstico: mostra o que o sistema e os logs do Xorg dizem
              (não altera nada)
  install     compila o openchrome 0.6.0 do Debian com o patch do HP 2133
              (painel 1024x600) e instala em /usr/local
  uninstall   remove o que o "install" criou e restaura os arquivos salvos

  -y, --yes   não fazer perguntas (a confirmação do painel continua)
  --force     ignorar a checagem da placa de vídeo (1106:3371)
EOF
}

confirm() {
    [ "$ASSUME_YES" = 1 ] && return 0
    local r
    read -r -p "$1 [s/N] " r || return 1
    case "$r" in s|S|sim|SIM|y|Y|yes) return 0 ;; *) return 1 ;; esac
}

has_via_gpu() {
    command -v lspci >/dev/null 2>&1 && lspci -nn 2>/dev/null | grep '1106:3371' >/dev/null
}

# ---------------------------------------------------------------- check ----
do_check() {
    local f out found=0

    msg "Sistema"
    echo "  kernel: $(uname -r) ($(uname -m))"
    if [ -r /etc/os-release ]; then
        ( . /etc/os-release; echo "  distribuição: ${PRETTY_NAME:-?}" )
    fi
    for f in product_name bios_version bios_date; do
        [ -r "/sys/class/dmi/id/$f" ] && echo "  $f: $(cat "/sys/class/dmi/id/$f")"
    done

    msg "Placa de vídeo"
    if command -v lspci >/dev/null 2>&1; then
        lspci -nn | grep -iE 'vga|display' | sed 's/^/  /'
    else
        warn "lspci não encontrado (apt install pciutils)"
    fi
    if has_via_gpu; then
        echo "  -> VIA VN896 (1106:3371) detectada"
    else
        echo "  -> placa 1106:3371 NÃO detectada"
    fi

    msg "Driver openchrome"
    dpkg-query -W -f='  pacote: ${Package} ${Version}\n' xserver-xorg-video-openchrome 2>/dev/null \
        || echo "  pacote xserver-xorg-video-openchrome não instalado"
    if [ -f "$DRV_DIR/openchrome_drv.so" ]; then
        echo "  driver corrigido instalado em $DRV_DIR"
    else
        echo "  driver corrigido NÃO instalado"
    fi

    msg "Framebuffer e linha de comando do kernel"
    echo "  cmdline: $(cat /proc/cmdline)"
    if [ -e /sys/class/graphics/fb0 ]; then
        echo "  fb0 existe: $(cat /sys/class/graphics/fb0/name 2>/dev/null) $(cat /sys/class/graphics/fb0/virtual_size 2>/dev/null)"
        echo "  (um fb0 do vesafb pode impedir o openchrome de mapear a memória de vídeo)"
    else
        echo "  fb0 não existe (bom para o openchrome)"
    fi
    if lsmod 2>/dev/null | grep '^viafb' >/dev/null; then
        echo "  viafb carregado (conflita com o openchrome)"
    else
        echo "  viafb não carregado"
    fi

    msg "Logs do Xorg"
    for f in /var/log/Xorg.0.log /var/log/Xorg.0.log.old \
             "$HOME/.local/share/xorg/Xorg.0.log" "$HOME/.local/share/xorg/Xorg.0.log.old"; do
        [ -r "$f" ] || continue
        out=$(grep -E 'Loading .*openchrome|Flat Panel Index|Flat Panel Native Resolution|Segmentation fault|Unable to map the frame buffer|VESA\(0\): No valid modes' "$f" 2>/dev/null)
        [ -n "$out" ] || continue
        found=1
        echo "  [$f]"
        echo "$out" | sed 's/^/    /'
    done
    [ "$found" = 1 ] || echo "  nenhum log relevante (rode o X uma vez com o openchrome e repita)"

    cat <<'EOF'

Como ler o resultado:
  - "Flat Panel Index: 9" + "Native Resolution: 1024x768" + "Segmentation fault"
      => é o problema descrito no README (use "install" se o seu painel for 1024x600)
  - "Unable to map the frame buffer"
      => existe um fb0 (vesafb) ocupando a memória de vídeo; veja a seção do GRUB no README
  - "Native Resolution: 1024x600" e driver em /usr/local/...
      => o driver corrigido está ativo
  - "VESA(0): No valid modes left"
      => o X está usando o driver vesa (preso em 640x480), não o openchrome
EOF
}

# ------------------------------------------------------------- preflight ---
preflight() {
    [ "$(id -u)" -ne 0 ] || die "rode como usuário comum; o script usa sudo quando precisa."
    command -v sudo >/dev/null 2>&1 || die "sudo não encontrado. Como root: apt install sudo && usermod -aG sudo $(id -un) (depois saia e entre de novo)."
    sudo -v || die "seu usuário não tem permissão de sudo."

    # shellcheck disable=SC1091
    . /etc/os-release
    if [ "${ID:-}" != "debian" ] || [ "${VERSION_CODENAME:-}" != "bookworm" ]; then
        warn "testado apenas no Debian 12 (bookworm); você está em: ${PRETTY_NAME:-desconhecido}."
        confirm "Continuar mesmo assim?" || exit 1
    fi
    if [ "$(dpkg --print-architecture)" != "i386" ]; then
        warn "arquitetura $(dpkg --print-architecture); o HP 2133 usa i386 (processador de 32 bits)."
        confirm "Continuar mesmo assim?" || exit 1
    fi
    if ! has_via_gpu; then
        if [ "$FORCE" = 1 ]; then
            warn "placa 1106:3371 não detectada; seguindo por causa de --force."
        else
            die "placa VIA 1106:3371 (VN896) não detectada. Use --force por sua conta e risco."
        fi
    fi
}

confirm_panel() {
    cat <<'EOF'

ATENÇÃO: o patch força 1024x600 sempre que a BIOS informa o painel como "índice 9".
Use somente se o painel do seu 2133 for de 1024x600 (confirme, por exemplo, pela
resolução máxima no Windows). O modelo de 1280x768 NÃO precisa deste patch.
A correção foi testada em uma única máquina (veja o README.md).

EOF
    local r
    read -r -p "Seu painel é de 1024x600 e você quer continuar? [s/N] " r || r=""
    case "$r" in s|S|sim|SIM|y|Y|yes) ;; *) die "cancelado." ;; esac
}

# ------------------------------------------------------------ install ------
ensure_deb_src() {
    if grep -rEqs '^[[:space:]]*deb-src[[:space:]]' /etc/apt/sources.list /etc/apt/sources.list.d/ \
       || grep -rEqs '^Types:.*deb-src' /etc/apt/sources.list.d/; then
        msg "deb-src já está habilitado."
    else
        msg "Habilitando deb-src em $SRC_LIST"
        { echo "$MARK"; echo "deb-src http://deb.debian.org/debian ${VERSION_CODENAME:-bookworm} main"; } \
            | sudo tee "$SRC_LIST" >/dev/null
    fi
    sudo apt-get update || die "apt-get update falhou (a máquina está com rede?)."
}

install_deps() {
    msg "Instalando ferramentas e dependências de compilação"
    sudo apt-get install -y build-essential fakeroot dpkg-dev python3 || die "falha ao instalar ferramentas."
    sudo apt-get build-dep -y xserver-xorg-video-openchrome || die "falha no build-dep (deb-src habilitado?)."
}

fetch_source() {
    msg "Baixando o código-fonte em $WORKDIR/src"
    rm -rf "$WORKDIR/src"
    mkdir -p "$WORKDIR/src"
    ( cd "$WORKDIR/src" && apt-get source xserver-xorg-video-openchrome ) || die "apt-get source falhou."
    SRC_DIR=$(find "$WORKDIR/src" -maxdepth 1 -type d -name 'xserver-xorg-video-openchrome-*' | head -n 1)
    [ -n "$SRC_DIR" ] || die "diretório do código-fonte não encontrado."
    case "$SRC_DIR" in
        *-0.6.0) ;;
        *) warn "versão do código-fonte diferente de 0.6.0 ($SRC_DIR); o patch confere o texto antes de aplicar e para se não bater." ;;
    esac
}

apply_patch() {
    msg "Aplicando o patch em src/via_fp.c"
    python3 - "$SRC_DIR/src/via_fp.c" <<'PYEOF' || die "o patch não pôde ser aplicado (o código-fonte é diferente do esperado)."
import sys

path = sys.argv[1]
s = open(path).read()

if "Local fix: HP 2133" in s:
    print("patch já estava aplicado")
    sys.exit(0)

# 1) painel: a BIOS do HP 2133 informa o índice 9 (1024x768), mas o painel é 1024x600
a_old = "    panel->useDithering = ViaPanelNativeModes[index].useDithering;\n"
a_new = a_old + """
    /* Local fix: HP 2133 BIOS reports index 9 (1024x768), but this
     * unit has a 1024x600 panel. */
    if (index == 9) {
        panel->NativeWidth = 1024;
        panel->NativeHeight = 600;
    }
"""

# 2) o modo gerado pelo driver sai sem nome; dar nome evita o segfault
b_old = "                    pDisplay_Mode->type = M_T_DRIVER | M_T_PREFERRED;\n"
b_new = b_old + "                    xf86SetModeDefaultName(pDisplay_Mode);\n"

for old, new in ((a_old, a_new), (b_old, b_new)):
    n = s.count(old)
    if n != 1:
        sys.exit("ERRO: trecho encontrado %d vezes, esperado 1:\n%s" % (n, old))
    s = s.replace(old, new)

open(path, "w").write(s)
print("patch aplicado")
PYEOF
    grep -q 'Local fix' "$SRC_DIR/src/via_fp.c" || die "patch não encontrado no arquivo após aplicar."
    cp "$SRC_DIR/src/via_fp.c" "$WORKDIR/via_fp.c.hp2133"
}

build_driver() {
    msg "Compilando (pode levar vários minutos no C7-M). Log: $WORKDIR/build.log"
    ( cd "$SRC_DIR" && DEB_BUILD_OPTIONS="nocheck parallel=$(nproc)" dpkg-buildpackage -b -uc -us ) \
        >"$WORKDIR/build.log" 2>&1 || {
        tail -n 30 "$WORKDIR/build.log"
        die "a compilação falhou; veja $WORKDIR/build.log"
    }
    NEW_SO=""
    local c
    for c in "$SRC_DIR/debian/xserver-xorg-video-openchrome/usr/lib/xorg/modules/drivers/openchrome_drv.so" \
             "$SRC_DIR/build/src/.libs/openchrome_drv.so"; do
        if [ -f "$c" ]; then NEW_SO="$c"; break; fi
    done
    [ -n "$NEW_SO" ] || NEW_SO=$(find "$SRC_DIR" -name openchrome_drv.so | head -n 1)
    [ -n "$NEW_SO" ] || die "openchrome_drv.so não foi gerado."
    cp "$NEW_SO" "$WORKDIR/openchrome_drv.so"
    NEW_SO="$WORKDIR/openchrome_drv.so"
    if cmp -s "$NEW_SO" /usr/lib/xorg/modules/drivers/openchrome_drv.so; then
        die "o driver compilado é idêntico ao do sistema; algo deu errado."
    fi
}

install_driver() {
    msg "Instalando o driver em $DRV_DIR"
    sudo install -d -m 755 "$DRV_DIR"
    sudo install -m 755 "$NEW_SO" "$DRV_DIR/openchrome_drv.so" || die "falha ao instalar o driver."
}

backup_conflicts() {
    local f
    shopt -s nullglob
    for f in "$CONF_DIR"/*.conf; do
        case "$(basename "$f")" in
            10-hp2133-modulepath.conf|20-hp2133-openchrome.conf) continue ;;
        esac
        if grep -Eiq '^[[:space:]]*Driver[[:space:]]+"(vesa|fbdev|openchrome|modesetting)"' "$f"; then
            warn "configuração de vídeo existente salva como $f$BAK"
            sudo mv "$f" "$f$BAK"
        fi
    done
    shopt -u nullglob
}

write_configs() {
    msg "Escrevendo a configuração do X"
    sudo install -d -m 755 "$CONF_DIR"
    backup_conflicts

    {
        echo "$MARK"
        echo 'Section "Files"'
        echo '    ModulePath "/usr/local/lib/xorg/modules,/usr/lib/xorg/modules"'
        echo 'EndSection'
    } | sudo tee "$MODPATH_CONF" >/dev/null

    {
        echo "$MARK"
        echo 'Section "Device"'
        echo '    Identifier "VIA"'
        echo '    Driver "openchrome"'
        echo '    Option "NoAccel" "true"'
        echo 'EndSection'
    } | sudo tee "$DEVICE_CONF" >/dev/null

    # precaução: o viafb do kernel conflita com o openchrome (normalmente nem carrega)
    {
        echo "$MARK"
        echo "blacklist viafb"
    } | sudo tee "$BLACKLIST_CONF" >/dev/null
}

check_grub() {
    local g=/etc/default/grub problem=0 r
    [ -r "$g" ] || return 0
    if grep -Eq '^GRUB_GFXPAYLOAD_LINUX=' "$g" && ! grep -Eq '^GRUB_GFXPAYLOAD_LINUX="?text"?' "$g"; then
        problem=1
    fi
    if grep -Eq '^GRUB_CMDLINE_LINUX(_DEFAULT)?=.*[ "](vga|video)=' "$g"; then
        problem=1
    fi
    if [ "$problem" = 1 ]; then
        warn "o GRUB está configurado para entregar um modo gráfico (vga=, video= ou GFXPAYLOAD) ao kernel."
        warn "isso cria o fb0 do vesafb, que impede o openchrome de mapear a memória de vídeo."
        if confirm "Ajustar o GRUB (cópia de segurança em $g$BAK)?"; then
            sudo cp -n "$g" "$g$BAK"
            if grep -Eq '^GRUB_GFXPAYLOAD_LINUX=' "$g"; then
                sudo sed -i 's/^GRUB_GFXPAYLOAD_LINUX=.*/GRUB_GFXPAYLOAD_LINUX=text/' "$g"
            fi
            sudo sed -i -E '/^GRUB_CMDLINE_LINUX(_DEFAULT)?=/ { s/ (vga|video)=[^ "]+//g; s/"(vga|video)=[^ "]+ ?/"/g }' "$g"
            sudo update-grub || warn "update-grub falhou; confira $g"
            GRUB_CHANGED=1
        else
            warn "GRUB não alterado; se o X falhar com 'Unable to map the frame buffer', veja o README."
        fi
    elif [ -e /sys/class/graphics/fb0 ]; then
        warn "existe um fb0 neste boot ($(cat /sys/class/graphics/fb0/name 2>/dev/null)); se o X falhar com 'Unable to map the frame buffer', veja o README."
    fi
}

do_install() {
    GRUB_CHANGED=0
    preflight
    confirm_panel
    ensure_deb_src
    install_deps
    mkdir -p "$WORKDIR"
    fetch_source
    apply_patch
    build_driver
    install_driver
    write_configs
    check_grub

    msg "Instalação concluída."
    [ "$GRUB_CHANGED" = 1 ] && echo "O GRUB foi alterado: REINICIE antes do primeiro teste."
    echo "Boot atual: $(systemctl get-default 2>/dev/null)"
    cat <<'EOF'

Próximos passos (detalhes no README.md, seção "Teste seguro"):
  1. Conecte o cabo de rede e acesse o netbook por SSH a partir de outro computador.
  2. Com o boot ainda em modo texto, teste o X:
       sudo Xorg :1 vt2 -nolisten tcp -logfile /var/tmp/xtest.log
     e, em outro terminal SSH:
       DISPLAY=:1 xsetroot -solid red
       grep -E "Loading .*openchrome|Native Resolution|Segmentation" /var/tmp/xtest.log
     O esperado: o driver em /usr/local/..., "Native Resolution: 1024x600"
     e a tela do netbook ficando vermelha. Encerre o X com Ctrl+C.
  3. Só depois de testar, para subir direto na tela de login:
       sudo systemctl set-default graphical.target

Para desfazer tudo: ./hp2133-openchrome-fix.sh uninstall
EOF
}

# ------------------------------------------------------------ uninstall ----
do_uninstall() {
    local f b orig
    [ "$(id -u)" -ne 0 ] || die "rode como usuário comum; o script usa sudo quando precisa."
    sudo -v || die "seu usuário não tem permissão de sudo."

    msg "Removendo o driver corrigido e as configurações criadas pelo script"
    sudo rm -f "$DRV_DIR/openchrome_drv.so"
    sudo rmdir --ignore-fail-on-non-empty "$DRV_DIR" /usr/local/lib/xorg/modules /usr/local/lib/xorg 2>/dev/null || true

    for f in "$MODPATH_CONF" "$DEVICE_CONF" "$BLACKLIST_CONF" "$SRC_LIST"; do
        if [ -f "$f" ] && grep -qF "$MARK" "$f"; then
            sudo rm -f "$f"
            echo "  removido: $f"
        fi
    done

    shopt -s nullglob
    for b in "$CONF_DIR"/*"$BAK"; do
        orig="${b%"$BAK"}"
        if [ ! -e "$orig" ]; then
            sudo mv "$b" "$orig"
            echo "  restaurado: $orig"
        fi
    done
    shopt -u nullglob

    if [ -f "/etc/default/grub$BAK" ]; then
        warn "o GRUB foi alterado pelo install; a cópia original está em /etc/default/grub$BAK."
        warn "para restaurar: sudo cp /etc/default/grub$BAK /etc/default/grub && sudo update-grub"
    fi
    msg "Pronto. A pasta $WORKDIR (código e patch) foi mantida; apague-a se não precisar mais."
    echo "Reinicie o X (ou o netbook) para voltar ao driver do pacote."
}

# ----------------------------------------------------------------- main ----
for arg in "$@"; do
    case "$arg" in
        check|install|uninstall) CMD="$arg" ;;
        -y|--yes) ASSUME_YES=1 ;;
        --force) FORCE=1 ;;
        -h|--help) usage; exit 0 ;;
        *) usage; die "argumento desconhecido: $arg" ;;
    esac
done
[ -n "$CMD" ] || { usage; exit 1; }

case "$CMD" in
    check)     do_check ;;
    install)   do_install ;;
    uninstall) do_uninstall ;;
esac
