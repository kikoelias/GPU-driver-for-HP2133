# HP 2133 Mini-Note no Debian 12: vídeo preso em 640x480 ou travando (VIA VN896, painel 1024x600)

Guia e script para quem instalou o Debian 12 (i386) em um **HP 2133 Mini-Note com painel de 1024x600** e ficou com um destes problemas:

- o X só sobe em **640x480** com o driver `vesa`;
- ao usar o driver `openchrome`, o **X cai e a máquina trava** (tela congela, SSH e ping caem).

A solução aqui é recompilar o `openchrome` 0.6.0 do próprio Debian com um patch local de duas mudanças e instalá-lo em `/usr/local`, sem tocar no pacote original.

> **Leia os limites antes de usar.**
> - Testado em **uma única máquina**: HP 2133, BIOS F.05 (08/2008), painel 1024x600, Debian 12 i386, kernel `6.1.0-59-686-pae`, Xorg 21.1.7, openchrome 0.6.0-5.
> - Serve **somente para o painel de 1024x600**. O modelo de 1280x768 não deve receber este patch.
> - É um patch local (um "hack"), não uma correção oficial do openchrome.
> - **Não testados:** suspender/retomar, aceleração de vídeo (a configuração usa `NoAccel`), reprodução de vídeo.

## Autoria e transparência

Este guia e o script foram **escritos pelo Claude** (assistente de IA da Anthropic, modelo Claude Sonnet 5.5) em uma sessão de depuração com o dono do netbook. Foi ele quem **executou todos os testes no hardware real** e colou os logs que sustentam o diagnóstico.

- O script `install` completo ainda **não foi validado de ponta a ponta** em uma instalação limpa. Cada passo foi feito à mão no netbook, e a automação foi conferida só com análise estática (`shellcheck`) e testes em arquivos de exemplo.
- **Revise o código antes de rodar.** O script usa `sudo`, instala pacotes e altera arquivos em `/etc`.
- As explicações da causa marcadas como "hipótese" não foram provadas.

## 1. Seu caso é este?

Rode o diagnóstico (não altera nada):

```bash
chmod +x hp2133-openchrome-fix.sh
./hp2133-openchrome-fix.sh check
```

Você provavelmente tem o mesmo problema se os logs do Xorg (`/var/log/Xorg.0.log`) mostram:

| No log | Significa |
|---|---|
| `VESA(0): No valid modes left` | o X caiu no driver `vesa`, preso em 640x480 |
| `Flat Panel Index: 9` seguido de `Flat Panel Native Resolution: 1024x768` | o openchrome 0.6.0 lê o painel errado (o painel real é 1024x600) |
| `Segmentation fault` logo depois | o X cai, e é aí que a máquina pode travar |
| `Unable to map the frame buffer` | outro problema: existe um `fb0` ocupando a memória de vídeo (veja a seção 6) |

Para confirmar que o painel é 1024x600, a forma mais simples é ver a resolução máxima no Windows (se ainda tiver) ou a especificação do seu modelo.

## 2. Instalação

Requisitos: usuário com `sudo`, rede (de preferência por cabo), algumas centenas de MB livres para as dependências de compilação e paciência (a compilação no processador C7-M leva vários minutos).

> Se o seu usuário não está no `sudoers`: como root, `apt install sudo && usermod -aG sudo SEU_USUARIO`, e saia e entre de novo.

```bash
./hp2133-openchrome-fix.sh install
```

O script faz, nesta ordem:

1. confere o sistema (Debian 12, i386, placa VIA `1106:3371`) e pede a confirmação de que o painel é 1024x600;
2. habilita `deb-src` se preciso e instala as dependências de compilação;
3. baixa o código-fonte do `xserver-xorg-video-openchrome` (0.6.0) e aplica o patch em `src/via_fp.c`;
4. compila (sem instalar nenhum `.deb`);
5. instala só o `openchrome_drv.so` em `/usr/local/lib/xorg/modules/drivers/`;
6. cria `10-hp2133-modulepath.conf` e `20-hp2133-openchrome.conf` em `/etc/X11/xorg.conf.d/`, guardando com sufixo `.bak-hp2133` qualquer configuração de vídeo anterior (`vesa`, `fbdev`, `openchrome`, `modesetting`);
7. bloqueia o módulo `viafb` do kernel (precaução: ele conflita com o openchrome);
8. se o GRUB entrega um modo gráfico ao kernel (`vga=`, `video=` ou `GFXPAYLOAD`), oferece corrigir, com cópia de segurança.

O código e o patch ficam em `~/openchrome-hp2133/`. **Guarde essa pasta**: se uma atualização do Xorg quebrar o driver, basta rodar o `install` de novo.

## 3. Teste seguro (antes de ligar o boot gráfico)

Se o driver falhar, a máquina pode travar. Por isso, **não** ative o login gráfico antes de testar. Deixe o boot em modo texto e acompanhe tudo por SSH.

1. Conecte o cabo de rede e entre no netbook por SSH a partir de outro computador.
2. Confirme o boot em modo texto: `systemctl get-default` deve mostrar `multi-user.target` (senão, `sudo systemctl set-default multi-user.target`).
3. Em um segundo terminal SSH, deixe gravando o disco, para o log sobreviver a um travamento:
   ```bash
   sudo sh -c 'while :; do sync; sleep 1; done'
   ```
4. No computador de apoio, deixe um `ping IP_DO_NETBOOK` rodando.
5. Inicie o X:
   ```bash
   sudo Xorg :1 vt2 -nolisten tcp -verbose 7 -logfile /var/tmp/xtest.log
   ```
6. Em outro terminal SSH:
   ```bash
   grep -E "Loading .*openchrome|Native Resolution|Modeline|Segmentation|\(EE\)" /var/tmp/xtest.log
   sudo apt install xterm
   DISPLAY=:1 xsetroot -solid '#336699'
   DISPLAY=:1 xterm &
   ```
   O esperado: o driver carregado de `/usr/local/lib/xorg/modules/drivers/openchrome_drv.so`, `Flat Panel Native Resolution: 1024x600`, um `Modeline "1024x600"` **com nome** (não `(null)`), nenhum `Segmentation fault`, e fundo azul com uma janela de terminal ocupando a tela do netbook.
   Observação: um X sem nenhum programa conectado mostra tela preta; por isso o `xterm`.
7. Encerre com `Ctrl+C` no terminal do X e confirme que o `ping` continua respondendo.
8. Teste o login gráfico: `sudo systemctl start lightdm`, entre na sessão, saia pelo menu e depois `sudo systemctl stop lightdm`.
9. Só então: `sudo systemctl set-default graphical.target` e reinicie.

**Se a máquina travar:** reinicie no botão e veja `tail -60 /var/tmp/xtest.log`. Se o boot gráfico já estiver ativo e travar, no menu do GRUB pressione `e`, acrescente `systemd.unit=multi-user.target` ao fim da linha que começa com `linux` e use `Ctrl+X`.

## 4. Desinstalar

```bash
./hp2133-openchrome-fix.sh uninstall
```

Remove o driver de `/usr/local`, os arquivos criados pelo script, restaura as configurações guardadas com `.bak-hp2133` e avisa onde está a cópia do GRUB, se ela foi alterada.

## 5. Manutenção

- O driver em `/usr/local` **não é atualizado pelo apt**. Se uma atualização do Xorg mudar a versão da interface de drivers, o X pode recusar o módulo e voltar ao 640x480. O log vai mostrar um erro de versão (ABI) do módulo openchrome. A solução é rodar `./hp2133-openchrome-fix.sh install` de novo.
- O pacote `xserver-xorg-video-openchrome` do Debian pode continuar instalado e ser atualizado; o X dá prioridade ao driver de `/usr/local`.
- Para confirmar qual driver está ativo: `grep -E "Loading .*openchrome|Native Resolution" /var/log/Xorg.0.log`.

## 6. Problemas comuns

**`Unable to map the frame buffer`.** Existe um `fb0` do vesafb ocupando a memória de vídeo. Isso aconteceu depois de configurar `GRUB_GFXMODE` junto com `GRUB_GFXPAYLOAD_LINUX=keep` ou `vga=`. Em `/etc/default/grub`, deixe `GRUB_GFXPAYLOAD_LINUX=text`, tire `vga=` e `video=` da linha de comando do kernel, rode `sudo update-grub` e reinicie. Confirme com `ls /sys/class/graphics/` (o esperado é só `fbcon`). O script oferece fazer isso. Opção **não testada**, se o `fb0` insistir em aparecer: `video=vesafb:off` na linha de comando do kernel.

**Tela preta com o X rodando.** Um X sem clientes desenha preto. Abra um `xterm` como no passo 6 do teste.

**Ainda cai com segmentation fault.** Rode `./hp2133-openchrome-fix.sh check` e guarde o log (`/var/tmp/xtest.log`). Verifique se o seu painel é mesmo 1024x600 e se a BIOS informa o índice 9: o patch só atua nesse caso.

**Nada de Wi-Fi.** Não faz parte deste guia. O Wi-Fi do 2133 costuma precisar de firmware não livre (`firmware-b43-installer` ou `firmware-brcm80211`, conforme o modelo).

## 7. O que não funcionou (para você economizar tempo)

| Tentativa | Resultado |
|---|---|
| Driver `vesa` do X, com `Modes`, `Monitor`, `Modeline`, profundidade 16 ou 24 | sempre 640x480: `no mode of this name` |
| `vga=0x403` / `vga=ask` no GRUB; `gfxpayload=` | sem efeito: o `videoinfo` do GRUB lista só modos de 640x480 |
| `fbdev` sobre o framebuffer do kernel | herda 640x480 |
| `viafb` do kernel (`viafb_mode=1024x600 viafb_lcd_panel_id=8`) | cria `fb0` em 1024x600, mas a tela fica **preta** (o driver não detectou o painel) |
| `openchrome` 0.6.0 do Debian, qualquer opção | segfault e travamento |
| `openchrome` 0.6.0 com `Monitor` "FP-1" e `Modeline` 1024x600 (contorno do bug upstream) | continua com segfault neste painel |
| `PanelSize`, `ForcePanel` | opções do openchrome antigo; não existem na 0.6.0 |
| `modesetting`, `simpledrm` | o kernel do Debian 12 não tem `simpledrm`, e não há driver DRM para este chip |
| `vbetool vbefp panelsize` | a BIOS responde "Panel id function not supported" |

## 8. Por que isso funciona (explicação técnica)

- A BIOS de vídeo do 2133 só entrega modos de 640x480 ao GRUB e ao driver `vesa`, apesar de o `hwinfo --framebuffer` listar o 1024x600. Sem EDID (`VESA VBE DDC read failed`), o `vesa` descarta os demais modos.
- O openchrome 0.6.0 não lê o EDID do painel interno: o comentário em `via_lvds_detect` diz que o registrador de rascunho CRTC 0x3F, preenchido pela BIOS, é o único meio de saber a resolução nativa. Neste 2133 o índice é **9**, que a tabela interna `ViaPanelNativeModes` traduz como 1024x768, mas o painel é 1024x600.
- Sem EDID, `via_lvds_get_modes` gera o modo com `xf86CVTMode` e **não lhe dá nome**. O log mostra `Modeline "(null)"`. Minha hipótese, consistente com todos os logs (segfault em endereço `0x0` nas duas rodadas, em pontos diferentes da inicialização do X), é que o Xorg quebra ao usar esse nome nulo.
- O travamento da máquina parece vir depois do segfault: o servidor tenta restaurar os registradores do chip e a última linha do log era `Entered viaIGA2Restore`. É uma hipótese, não foi provada. Se o servidor não cai, a restauração roda normalmente: encerrar o X e fazer logout funcionaram sem travar.
- O patch faz duas mudanças em `src/via_fp.c`: (1) se o índice é 9, usa 1024x600; (2) chama `xf86SetModeDefaultName` no modo gerado. Não sei dizer qual das duas é a decisiva, porque foram testadas juntas.

## 9. Referências

- Bug upstream "HPmini 2133 wrong resolution on openchrome v0.6 (1024x768 instead of 1024x600)": <https://bugs.freedesktop.org/show_bug.cgi?id=107412>
- Relato de 2020 com o mesmo diagnóstico (índice 9 lido como 1024x768): <https://lists.freedesktop.org/archives/openchrome-users/2020-April/007354.html>

## 10. Quer ajudar?

Se testar em outro 2133, conte o resultado (modelo, versão da BIOS, resolução do painel, versão do Debian e se funcionou). Qualquer relato de suspender/retomar ou de aceleração de vídeo é especialmente útil.

---

## English summary

*Written by Claude (Anthropic AI assistant) together with the netbook's owner, who ran every test on the real hardware. The full `install` flow has not been validated end to end on a clean install; please review the code before running it (it uses `sudo` and edits files under `/etc`).*

**HP 2133 Mini-Note (VIA VN896, 1024x600 panel) on Debian 12 i386: stuck at 640x480 or hard-freezing with openchrome.**
Debian's openchrome 0.6.0 reads the BIOS scratch-pad panel index (9) as 1024x768 and generates a nameless mode, which makes Xorg segfault; the machine then hangs while the driver restores the chip. `hp2133-openchrome-fix.sh install` rebuilds the Debian source package with a two-change local patch (force 1024x600 for index 9, name the generated mode) and installs only `openchrome_drv.so` into `/usr/local/lib/xorg/modules`, plus an `xorg.conf.d` snippet. Use `check` to diagnose and `uninstall` to revert. Tested on a single machine (BIOS F.05, 1024x600 panel, Debian 12.x, kernel 6.1.0-59-686-pae); **not for the 1280x768 model**. Suspend/resume and acceleration are untested. Upstream bug: freedesktop.org #107412.
