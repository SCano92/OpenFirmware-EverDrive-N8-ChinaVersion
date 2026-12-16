; eeprom.s — partidas de las EEPROM serie del Bandai (mappers 16, 157 y 159). GPL-3.0-or-later, código propio.
;
; La EEPROM del juego vive en la FPGA (hdl/rtl/eeprom_24c0x.v, en el 100.RBF), no en la PRG-RAM con pila. En el
; modo OS el mapper está en reset y su memoria se ve en una ventana (hdl/rtl/mapper_bandaifcg.v):
;   $5400-$54FF  EEPROM principal (24C02 de 256 bytes; la 24C01 del 159 usa $5400-$547F)
;   $5500-$557F  24C01 del cartucho del Datach (Battle Rush)
;   $5580-$55FF  se lee $A5 (con otro RBF, o recién encendida la consola, ahí hay bus abierto: $55)
; El RBF sigue cargado tras un RESET, así que la memoria sobrevive al RESET pero no al apagado.
;
; La partida pasa por el banco 8 de la PRG-RAM ($6E00-$6FFF, un sector): partida.s lee ahí el .srm al lanzar
; (pt_eep) y lo escribe desde ahí al guardar. Formato del .srm: los bytes de la EEPROM tal cual, 256 (16 y 157),
; 128 (159) o 384 (157 con la 24C01 del cartucho: 256 de la base y después 128 del cartucho), como los .sav de los
; emuladores (Mesen2 los llama .eeprom256 y .eeprom128; el de 384, en dos archivos).
;
; La ranura 2 lleva además, en sus últimos 1024 bytes (OVL_FUENTE = $7C00, segmento FUENTEOVL), los glifos de $80-$FF de la
; fuente (los de $20-$7F van en la ROM): principal.s (fuente_alta) carga la ranura tras montar la tarjeta y los sube a la PPU.
;
; Es el overlay 2 (segmento EEPOVL: overlay.s lo lee de la tarjeta al banco 8, $7000, justo antes de cada llamada; ahí
; eep_cargar, eep_volcar y eep_aviso de overlay.s son los trampolines): se llama con el banco 8 en la ventana. Entradas
; desde $7010: eep_cargar, eep_volcar, eep_aviso, ult_guardar, ult_cargar.
;   eep_cargar  (con el RBF del juego ya en el FPGA, antes de saltar) $6E00 -> ventana, y la relee. Acarreo = 1
;               (A = L_EEPROM) si no coincide o no está la firma $A5: no se lanza.
;   eep_volcar  (al guardar, con la marca de partida pendiente de EEPROM) ventana -> $6E00. Acarreo = 1 (A = 0) si no está
;               la firma: la FPGA se recargó (apagado) y la partida de esta sesión se perdió.
;   eep_aviso   (al lanzar) «Pulsa RESET antes de apagar» (la ayuda del mensaje 26, en el idioma activo) en la fila de mensajes, 1,5 s con la pantalla encendida.
;   ult_guardar (al lanzar; guardar_ultimo de overlay.s) la ruta y el cursor del juego que se lanza, en el banco 8 ($6040).
;   ult_cargar  (al encender; cargar_ultimo) si el banco 8 tiene un último juego válido y su carpeta sigue ahí, lo pone en
;               la ruta y el cursor. Las dos estaban en principal.s hasta el 2026-12-12 (se movieron para hacer sitio en la ROM).

        .setcpu "6502"
        .include "os.inc"
        .include "textos_ids.inc"

        .import unif_ovl
        .importzp l_n20, l_mapper
        .import l_cfg, sector, pt_eep_tam, pt_sect_nueva
        .import ppu_dir, cadena, espacio, sin_scroll, txt_ptr
        .import ruta_n, abrir_actual, dir_siguiente
        .importzp ptr, dir_ent, cur_k, cur_k_ok, sel_k, tmp

EEP     = $5400
EEP_X   = $5500
EEP_ID  = $5580
FIRMA   = $A5
BUF_E   = $6E00
FILA_MSJ = $2000 + 26 * 32 + 1    ; la fila de información del menú (principal.s)

        .segment "EEPOVL"
        ovl_cabecera OVL_EEP
        jmp     eep_cargar              ; $7010
        jmp     eep_volcar              ; $7013
        jmp     eep_aviso               ; $7016
        jmp     ult_guardar             ; $7019
        jmp     ult_cargar              ; $701C
        jmp     unif_ovl                ; $701F (unif.s)
        jmp     eep_tam_partida         ; $7022

; ------------------------------------------------------------------------------------------------ último juego
; En el banco 8 (PRG-RAM con pila, detrás de la marca de partida): "N8UL", la ruta (RUTA_TAM bytes), la k del juego en su
; carpeta (2) y la suma ($5A + todo). El overlay ya corre con el banco 8 en la ventana.
ULT = $6040
ult_guardar:
        ldx     #3
@f:     lda     firma_ult,x
        sta     ULT,x
        dex
        bpl     @f
        lda     #$5A
        sta     tmp
        ldx     #0
@r:     lda     ruta_n,x
        sta     ULT+4,x
        clc
        adc     tmp
        sta     tmp
        inx
        cpx     #RUTA_TAM
        bne     @r
        lda     sel_k                   ; el juego: su k en la carpeta
        sta     ULT+4+RUTA_TAM
        clc
        adc     tmp
        sta     tmp
        lda     sel_k+1
        sta     ULT+5+RUTA_TAM
        clc
        adc     tmp
        sta     ULT+6+RUTA_TAM
        rts

ult_cargar:
        ldx     #3
@f:     lda     ULT,x
        cmp     firma_ult,x
        bne     @no
        dex
        bpl     @f
        lda     #$5A
        ldx     #0
@s:     clc
        adc     ULT+4,x
        inx
        cpx     #RUTA_TAM + 2
        bne     @s
        cmp     ULT+6+RUTA_TAM
        bne     @no
        lda     ULT+4                   ; profundidad
        cmp     #PROF + 1
        bcs     @no
        ldx     #0
@c:     lda     ULT+4,x
        sta     ruta_n,x
        inx
        cpx     #RUTA_TAM
        bne     @c
        lda     ULT+4+RUTA_TAM
        sta     cur_k
        lda     ULT+5+RUTA_TAM
        sta     cur_k+1
        lda     #1
        sta     cur_k_ok
        lda     ruta_n                  ; la carpeta tiene que seguir siendo una carpeta: su primera entrada es «.»
        beq     @si
        jsr     abrir_actual
        jsr     dir_siguiente
        bcs     @raiz
        ldy     #10
@p:     lda     (dir_ent),y
        cmp     n_punto,y
        bne     @raiz
        dey
        bpl     @p
        ldy     #11
        lda     (dir_ent),y
        and     #$10
        beq     @raiz
@si:    rts
@raiz:  lda     #0
        sta     ruta_n
        sta     cur_k_ok
@no:    rts

firma_ult:  .byte "N8UL"
n_punto:    .byte ".          "

eep_cargar:
        ldx     #0
@c:     lda     BUF_E,x
        sta     EEP,x
        cmp     EEP,x
        bne     @mal
        lda     BUF_E+$80,x
        sta     EEP+$80,x
        cmp     EEP+$80,x
        bne     @mal
        lda     BUF_E+$100,x
        sta     EEP_X,x
        cmp     EEP_X,x
        bne     @mal
        inx
        bpl     @c
        lda     EEP_ID
        cmp     #FIRMA
        bne     @mal
        clc
        rts
@mal:   lda     #L_EEPROM
        sec
        rts

eep_volcar:
        lda     EEP_ID
        cmp     #FIRMA
        bne     @no
        lda     EEP_ID+$7F
        cmp     #FIRMA
        bne     @no
        ldx     #0
@c:     lda     EEP,x
        sta     BUF_E,x
        lda     EEP+$80,x
        sta     BUF_E+$80,x
        lda     EEP_X,x
        sta     BUF_E+$100,x
        inx
        bpl     @c
        clc
        rts
@no:    lda     #0                      ; (A = 0: no es un fallo de ovl_cargar, que da A = L_SD)
        sec
        rts

; La pantalla está apagada (lanzar_sel) y sin NMI: se espera el VBlank leyendo PPUSTATUS.
eep_aviso:
        lda     #>FILA_MSJ
        ldx     #<FILA_MSJ
        jsr     ppu_dir
        ldx     #T_A0 + 2 * M_EEPPERD   ; la ayuda del mensaje 26 en el idioma de la ranura (idioma.s)
        jsr     txt_ptr
        jsr     cadena
        sty     ptr                     ; (ya no hace falta ptr) letras que ocupa
        lda     #ANCHO
        sec
        sbc     ptr
        beq     @sin_rell
        tax
@b:     jsr     espacio
        dex
        bne     @b
@sin_rell:
        jsr     sin_scroll
        ldx     #90
@v:     bit     PPUSTATUS
        bpl     @v
        lda     #%00001010
        sta     PPUMASK
        dex
        bne     @v
        lda     #0
        sta     PPUMASK
        rts

        .segment "FUENTEOVL"
        .incbin "fuente_alta.glf"       ; 128 glifos de 8 bytes: los códigos $80-$FF (fuente.py)

        .segment "EEPOVL"
; ------------------------------------------------------------------------------------------------ tam_partida
; (desde lanzar.s, por el trampolín tam_partida de overlay.s; aquí desde la 1.3.0.41 para hacer sitio en la ROM)
; EEPROM serie del Bandai (eeprom.s): 159 = 24C01 (128 bytes), 16 con pila = 24C02 (256), 157 (Datach) = 24C02 de la
; base (256) y, con pila, la 24C01 del cartucho detrás (384). La partida es un sector. Sin EEPROM, pt_eep_tam = 0.
eep_tam_partida:
        lda     #0
        sta     pt_eep_tam
        sta     pt_eep_tam+1
        lda     l_n20                   ; los mappers 256 en adelante (NES 2.0) no son los de 8 bits con el mismo nombre
        and     #$0F
        bne     @tam
        lda     l_mapper
        cmp     #159
        bne     @n16
        lda     #$80
        sta     pt_eep_tam
        bne     @eep
@n16:   cmp     #16
        bne     @n157
        lda     l_cfg
        and     #$02
        beq     @tam
@e256:  inc     pt_eep_tam+1
@eep:   lda     #1
        sta     pt_sect_nueva
        clc
        rts
@n157:  cmp     #157
        bne     @tam
        lda     l_cfg
        and     #$02
        beq     @e256
        lda     #$80
        sta     pt_eep_tam
        bne     @e256
@tam:   lda     #16
        sta     pt_sect_nueva
        lda     sector+7
        and     #$0C
        cmp     #$08
        bne     @ines
        lda     sector+10
        lsr
        lsr
        lsr
        lsr
        beq     @ines
        sec
        sbc     #7                      ; 64 << 7 = 8 KiB
        bcc     @ya
        cmp     #3
        bcc     :+
        lda     #3                      ; 64 KiB como mucho
:       tax
        lda     #16
@d:     cpx     #0
        beq     @fin
        asl
        dex
        jmp     @d
@ines:  lda     l_n20
        and     #$0F
        bne     @ya
        lda     l_mapper
        cmp     #5
        bne     @ya
        lda     #64
@fin:   sta     pt_sect_nueva
@ya:    clc
        rts

; Cabecera iNES / NES 2.0 que hay en `sector`: l_prg16, l_chr8, l_cfg (byte 6 & $1B), l_trainer, l_mapper (bits 7-0) y
; l_n20 (byte 8 de NES 2.0).
; Acarreo = 1 si no se puede lanzar (A = L_NOINES, L_TAM o L_SINMAPPER). La usa también el menú (información).
