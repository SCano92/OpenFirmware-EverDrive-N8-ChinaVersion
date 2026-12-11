; opciones.s — pantalla de opciones del menú (Select+Start). GPL-3.0-or-later, código propio.
;
; Nueve opciones; ▲ o ▼ eligen una (la elegida, en rojo —la FPGA sirve la fuente roja en sus filas: REG_ROJA—; da la vuelta) y ◀ ▶ la cambian:
;  - Idioma («Language / Idioma», igual en los tres): inglés, español o portugués de Brasil (de fábrica, inglés). Cargar
;    un idioma lee su bloque de EDFC/LANG.BIN (idioma.s); si no se puede, se queda el de antes, la pantalla avisa
;    (L_SINLANG) y el valor no cambia. Tras cambiarlo, la pantalla se repinta entera con la pantalla apagada y, al salir de
;    las opciones, principal.s vuelve a recorrer la carpeta (releer_lista: la lectura de LANG.BIN usó la zona de trabajo).
;  - Diagnóstico: Sí o No (de fábrica, No). Con Sí, el menú enseña el arranque, los contadores, la tarjeta y el mando
;    en vivo (principal.s: pintar_fijos); sin él, esas filas quedan vacías y la lista tiene más sitio.
;  - Colores: Clásico, Azul, Verde o Ámbar (da la vuelta). Se ve al momento: al cambiarlo se escriben en la paleta de la
;    PPU sus tres colores (fondo, texto, elegido; principal.s: temas), y al arrancar los sube `paleta`.
;  - Último juego al encender: Sí o No (de fábrica, Sí). Con No, el arranque en frío abre la raíz con el cursor arriba.
;  - Último juego tras RESET: Sí o No (de fábrica, Sí). Con No, al volver de un juego con RESET el menú abre la raíz con el
;    cursor arriba (la partida se guarda igual).
;  - Volumen, Controles y Acerca de: A o ▶ enseñan una página; B, A o Start vuelven a la opción (en Volumen, solo B o Start).
;    Controles: botones del menú y de los juegos; Acerca de: autor, licencia y dirección. Volumen: el volumen del sonido de
;    expansión de cada chip (FDS, VRC6, VRC7, 5B, N163, MMC5; solo llega a la consola en la Famicom): ▲ ▼ eligen el chip y
;    ◀ ▶ cambian su paso, de -4 a +4 (vol_reg 0-8; el 0 = 4 = el volumen calibrado de ese chip, ver hdl/rtl/n8_top.v). El
;    lanzador escribe en el reg 137 del FPGA el paso del chip del mapper del juego (docs/sonido-volumen.md).
; B o Start vuelven a la lista y lo guardan en el banco 8 (PRG-RAM con pila, $6120: "N8OP", +4 paso del FDS, +5 suma $5A +
; paso, +6 opciones, +7 suma + $A5, +8..+13 pasos de FDS, VRC6, VRC7, 5B, N163 y MMC5, +14 suma $5A + los seis). +4 y +5 se
; siguen escribiendo (con el del FDS) para que un OS de la v1.0.0 los lea. Opciones (opc_bits): bit 0 = diagnóstico, bit 1 =
; 1 si NO se abre el último juego al encender (así un N8OP con 0 da «Sí»), bits 2-3 = el tema de colores, bits 4-5 = el
; idioma (0 inglés, 1 español, 2 portugués), bit 6 = 1 si NO se vuelve al juego tras RESET, bit 7 = 1 con los trucos Game Genie
; activados (de fábrica 0 = No: con No, gg.s no se carga ni al lanzar ni con Start).
;  - Trucos Game Genie: Sí o No (de fábrica, No); el valor va en la misma fila que la etiqueta (columna 23).
; opc_cargar (principal.s) lo lee al arrancar; si las opciones no cuadran (un N8OP de antes de que existieran), todo
; vuelve a fábrica (inglés) y el volumen sigue valiendo (un N8OP de la v1.0.0 vale para los seis chips).
;
; Todos los textos vienen del bloque de idioma (textos.json, por su desplazamiento T_*: idioma.s). Cada pantalla es una
; lista de registros «texto, dirección de la PPU» (opc_regs); las líneas que no se traducen (versión, autor, direcciones)
; van en registros con el texto dentro (textos_fijos de principal.s).
;
; No cabe en la ROM del OS: es el overlay 1 (segmento OPCOVL: código, listas y tablas, en la ranura de 4 KiB de la cola
; del OS.BIN; overlay.s lo lee de la tarjeta al banco 8, $7000-$7FFF, y principal.s: opciones salta a su entrada,
; $7010). Corre con el banco 8 en la ventana $6000 y no cambia el reg 129 mientras corre (releer_lista, que lo cambia,
; lo deja otra vez en el 8). Las rutinas residentes que llama (idioma_cargar, releer_lista...) no pueden cargar otro overlay.
; Ocupa las filas 3-27 de la pantalla: al salir, las rehace principal (pintar_fijos) y la lista vuelve a subir entera
; (subir_filas).
; Con la pantalla encendida solo escribe en la PPU justo tras esperar la NMI (VBlank), y solo lo que cambia (las
; etiquetas de la opción de antes y la nueva, o el valor que se toca): repintarlo todo no cabe en el VBlank. Las
; páginas enteras (al entrar, al cambiar de idioma y al entrar y salir de Controles) se pintan con la pantalla apagada.

        .setcpu "6502"
        .include "os.inc"
        .include "version.inc"
        .include "textos_ids.inc"

        .import mjo_inicial, mjo_recargar
        .import compon_ayuda, vol_reg, opc_bits, ppu_dir, textos_fijos, espacio, sin_scroll, repetir, subir_filas, reencender
        .import firma_opc, pintar_fijos, temas, cadena, txt_ptr, idioma_cargar, releer_lista, fila_roja, fila_info
        .importzp ptr, nmis, botones, antes, nuevos, fila_sub, filas_pend, sel_ant

NT       = $2000
OPC      = $6120
OPCIONES = 9                    ; idioma, diagnóstico, colores, último juego (encender y RESET), trucos Game Genie, volumen, controles, acerca de
FILA_ENC = NT + 4 * 32 + 1      ; el título (la cabecera de la lista)
FILA_IDI = NT + 7 * 32 + 3      ; el idioma
FILA_DV  = NT + 10 * 32 + 3     ; el diagnóstico: Sí / No
FILA_COL = NT + 13 * 32 + 3     ; el tema de colores
FILA_UL  = NT + 16 * 32 + 3     ; el último juego al encender: Sí / No
FILA_UR  = NT + 19 * 32 + 3     ; el último juego tras RESET: Sí / No
FILA_GG  = NT + 20 * 32 + 23    ; los trucos Game Genie: Sí / No (a la derecha de su etiqueta)
FILA_D1  = NT + 24 * 32 + 3     ; la descripción de la opción elegida, línea 1
FILA_D2  = NT + 25 * 32 + 3     ; y línea 2

.macro en dir
        lda     #>(dir)
        ldx     #<(dir)
        jsr     ppu_dir
.endmacro

.macro texto dir, cad
        .byte   >(dir), <(dir)
        .byte   cad, 0
.endmacro

.macro reg id, dir              ; un texto del idioma (T_*) en una dirección de la PPU
        .byte   id, >(dir), <(dir)
.endmacro

        .segment "ZEROPAGE"
opc_lp:     .res 2              ; lista de registros que pinta opc_regs

        .segment "FDSBSS"
opc_sel:    .res 1              ; opción elegida: 0 = idioma, 1 = diagnóstico, 2 = colores, 3 = último juego al encender, 4 = tras
                                ; RESET, 5 = trucos Game Genie, 6 = volumen, 7 = controles, 8 = acerca de
                                ; (en la página de volumen: 9-14 = el chip FDS, VRC6, VRC7, 5B, N163 o MMC5)
opc_ini:    .res 1              ; la primera y la de después de la última opción elegible (0 y 9; en la página de volumen, 9 y 15)
opc_fin:    .res 1
opc_c:      .res 1              ; la fila de volumen que se pinta (8-13) y su paso
opc_p:      .res 1
opc_ant:    .res 1              ; la elegida antes de este fotograma
opc_i:      .res 1
opc_y:      .res 1
opc_w:      .res 1              ; ancho al que rellena `rellena`
opc_tmp:    .res 1
opc_fresco: .res 1              ; lo pulsado de nuevo en este fotograma, sin las repeticiones
opc_nuevo:  .res 1              ; idioma al que se cambia
opc_idi_cambio: .res 1          ; 1 = se ha cambiado de idioma: al salir hay que volver a recorrer la carpeta
opc_fallo:  .res 1              ; 1 = no se pudo cargar el idioma: la próxima vez que se pinta, el aviso

        .segment "OPCOVL"
        ovl_cabecera OVL_OPC
        jmp     opc_pantalla            ; $7010
        jmp     mjo_inicial             ; $7013 (mj_ovl.s: multijuego)
        jmp     mjo_recargar            ; $7016

opc_pantalla:
        lda     #$FF                    ; aquí la fila 26 es la ayuda: sin el color de la línea de información
        jsr     fila_info
        lda     #0
        sta     opc_sel
        sta     opc_idi_cambio
        sta     opc_fallo
        sta     opc_ini
        lda     #9
        sta     opc_fin
@dibuja:                                ; (también al cambiar de idioma y al volver de Controles, con la misma opción elegida)
        lda     #0
        sta     PPUMASK
        jsr     limpiar
        lda     #<regs_opc              ; los textos fijos de las opciones o de la página de volumen
        ldx     #>regs_opc
        ldy     opc_sel
        cpy     #9
        bcc     :+
        lda     #<regs_vol
        ldx     #>regs_vol
:       sta     opc_lp
        stx     opc_lp+1
        jsr     opc_regs
        ldx     opc_fin
@e:     dex
        stx     opc_i
        jsr     opc_etq
        ldx     opc_i
        jsr     opc_val
        ldx     opc_i
        cpx     opc_ini
        bne     @e
        jsr     opc_desc
        lda     opc_fallo
        beq     :+
        jsr     opc_aviso
        lda     #0
        sta     opc_fallo
:       jsr     opc_roja                ; la fila en rojo, para la pantalla encendida
        jsr     encender                ; (Select+Start, todavía pulsados, no cuentan)
@bucle: jsr     espera_pad
        lda     nuevos
        sta     opc_fresco              ; (el idioma solo cambia con una pulsación nueva: mantener ◀ o ▶ no recarga)
        jsr     repetir                 ; mantener ◀ o ▶ repite
        lda     nuevos
        and     #%01010000              ; B o Start: volver
        beq     :+
        lda     opc_sel
        cmp     #9
        bcs     @vsal
        jmp     @salir
@vsal:  lda     #6                      ; (de la página de volumen, a las opciones con Volumen elegido)
        sta     opc_sel
        lda     #0
        sta     opc_ini
        lda     #9
        sta     opc_fin
        jmp     @dibuja
:
        lda     opc_sel
        sta     opc_ant
        sec
        sbc     #6                      ; Volumen, Controles y Acerca de (6-8): A o ▶ abren su página
        cmp     #3
        bcs     @mover
        lda     nuevos
        and     #%10000001
        bne     @ctl
@mover: lda     nuevos
        and     #%00000100              ; abajo: la siguiente (de la última, la primera)
        beq     :+
        ldx     opc_sel
        inx
        cpx     opc_fin
        bcc     @a
        ldx     opc_ini
@a:     stx     opc_sel
:       lda     nuevos
        and     #%00001000              ; arriba: la anterior
        beq     :+
        ldx     opc_sel
        cpx     opc_ini
        bne     @b
        ldx     opc_fin
@b:     dex
        stx     opc_sel
:       lda     opc_sel                 ; la elección ha cambiado: se repintan lo de la de antes y la nueva
        cmp     opc_ant
        beq     :+
        jsr     opc_mueve
:       lda     nuevos
        and     #%00000011              ; ◀ o ▶: cambia el valor de la opción elegida y se repinta solo ese
        beq     @sin
        lda     opc_sel
        bne     @otra
        lda     opc_fresco              ; el idioma: lee la SD (varios fotogramas) y repinta la pantalla entera
        and     #%00000011
        beq     @sin
        jsr     opc_idioma
        jmp     @dibuja
@otra:  jsr     opc_cambia
        ldx     opc_sel
        jsr     opc_val
@sin:   lda     nuevos
        beq     @sig
        jsr     sin_scroll              ; (algo se ha escrito en la PPU)
@sig:   jmp     @bucle
@ctl:   lda     opc_sel
        cmp     #6
        bne     @pag
        lda     #9                      ; la página de volumen: los seis chips (9-14), el primero elegido
        sta     opc_sel
        sta     opc_ini
        lda     #15
        sta     opc_fin
        jmp     @dibuja
@pag:   lda     #0
        sta     PPUMASK
        lda     #$FF                    ; (Controles y Acerca de no tienen fila elegida)
        jsr     fila_roja
        jsr     limpiar
        ldx     opc_sel
        lda     pag_tr_lo-7,x
        sta     opc_lp
        lda     pag_tr_hi-7,x
        sta     opc_lp+1
        lda     pag_fj_lo-7,x
        sta     ptr
        lda     pag_fj_hi-7,x
        sta     ptr+1
        jsr     textos_fijos
        jsr     opc_regs
        jsr     encender
@cw:    jsr     espera_pad              ; B, A o Start: otra vez las opciones
        lda     nuevos
        and     #%11010000
        beq     @cw
        jmp     @dibuja
@salir: jsr     opc_guardar
        lda     #0
        sta     PPUMASK
        lda     #$FF                    ; la lista vuelve sin fila en rojo (principal.s: cursor la pone)
        jsr     fila_roja
        lda     #FILA_INFO_T            ; y con la línea de información en su color
        jsr     fila_info
        lda     opc_idi_cambio          ; idioma nuevo: la carpeta otra vez (deja el banco 8 en la ventana)
        beq     :+
        jsr     releer_lista
:       jsr     pintar_fijos            ; las filas 3, 5 y 27 según el diagnóstico
        jsr     compon_ayuda            ; la fila 27 también va por la cola (con la ayuda de un error, si la hay)
        lda     #0                      ; la lista otra vez: cabecera, las filas, la información y la fila 27
        sta     fila_sub
        ldx     #FILAS + 3
        stx     filas_pend
        jsr     subir_filas
        lda     #$FF                    ; el cursor se vuelve a pintar
        sta     sel_ant
        jmp     reencender

; Una pulsación nueva (sin repetir) cada fotograma: espera la NMI y deja en `nuevos` lo que se ha pulsado desde antes.
espera_pad:
        jsr     espera_nmi
        lda     antes
        eor     #$FF
        and     botones
        sta     nuevos
        lda     botones
        sta     antes
        rts

espera_nmi:
        lda     nmis
@vb:    cmp     nmis
        beq     @vb
        rts

; Cierra lo escrito en este VBlank (el scroll otra vez a cero) y espera al siguiente.
fin_paso:
        jsr     sin_scroll
        jmp     espera_nmi

; Cambio de opción elegida (ya estamos justo tras la NMI): la fila en rojo es solo el registro de la FPGA; la descripción de la
; nueva (dos líneas) no cabe en un VBlank con lo demás, así que va en dos fotogramas.
opc_mueve:
        jsr     opc_roja
        ldx     #0
        jsr     opc_dl
        jsr     fin_paso
        ldx     #1
        jsr     opc_dl
        jmp     fin_paso                ; (lo pulsado entretanto se lee en el siguiente fotograma)

; REG_ROJA según la opción elegida: las cinco primeras tienen etiqueta y valor en dos filas seguidas (bit 6); Volumen, Controles y
; Acerca de, y cada chip de la página de volumen, una sola fila.
opc_roja:
        ldx     opc_sel
        lda     roja_reg,x
        jmp     fila_roja

; Las dos líneas de la descripción de la opción elegida (con la pantalla apagada).
opc_desc:
        ldx     #0
        jsr     opc_dl
        ldx     #1
; La línea X (0 o 1) de la descripción de la opción elegida (filas 24 y 25).
opc_dl:
        stx     opc_tmp
        lda     opc_sel
        asl
        ora     opc_tmp
        pha
        txa
        asl
        asl
        asl
        asl
        asl
        adc     #<FILA_D1               ; (la segunda fila está 32 columnas más allá: mismo byte alto)
        tax
        lda     #>FILA_D1
        jsr     ppu_dir
        pla
        tax
        lda     desc,x
; Una línea de descripción: A = texto ($FF = ninguno), rellena con espacios hasta las 28 columnas.
opc_una:
        ldy     #0
        cmp     #$FF
        beq     @r
        tax
        jsr     txt_ptr
        jsr     cadm
@r:     lda     #28
        jmp     rellena

; Enciende la pantalla (pintada con ella apagada) en un VBlank; lo que esté pulsado ahora no cuenta.
encender:
        lda     #$FF
        sta     antes
        lda     nmis
@vb:    cmp     nmis
        beq     @vb
        jsr     sin_scroll
        lda     #%00001010
        sta     PPUMASK
        rts

; Filas 3-27 en blanco (con la pantalla apagada).
limpiar:
        en      NT + 3 * 32
        ldx     #25
@f:     ldy     #32
@c:     jsr     espacio
        dey
        bne     @c
        dex
        bne     @f
        rts

; Pinta la lista de registros (opc_lp): cada uno es el texto del idioma (T_*) y su dirección en la PPU; acaba en $FF.
opc_regs:
        ldy     #0
@r:     lda     (opc_lp),y
        cmp     #$FF
        beq     @fin
        tax
        jsr     txt_ptr
        iny
        lda     (opc_lp),y
        pha
        iny
        lda     (opc_lp),y
        tax
        pla
        jsr     ppu_dir
        sty     opc_y
        jsr     cadena
        ldy     opc_y
        iny
        bne     @r
@fin:   rts

; Rellena con espacios hasta A columnas (Y = las ya escritas).
rellena:
        sta     opc_w
@p:     cpy     opc_w
        bcs     @f
        jsr     espm
        iny
        bne     @p
@f:     rts

; Un carácter (A) o un espacio; no tocan X ni Y.
espm:   lda     #' '
pon:    sta     PPUDATA
        rts

; Escribe el texto de 0 terminado de ptr; deja en Y las letras.
cadm:   ldy     #0
@c:     lda     (ptr),y
        beq     @f
        sta     PPUDATA
        iny
        bne     @c
@f:     rts

; Tras «◀ » y el valor (Y = las letras del valor): « ▶» pegada al valor y el resto de la fila en blanco hasta 28 columnas
; (borra un valor anterior más largo).
cola:   ldx     #28
cola_w: iny
        iny                             ; («◀ »)
        jsr     espm
        lda     #C_CURSOR
        jsr     pon
        iny
        iny                             ; (« ▶»)
        txa
        jmp     rellena

; La etiqueta de la opción X, en su fila.
opc_etq:
        cpx     #9
        bcc     :+
        rts                             ; (las filas de la página de volumen llevan su nombre dentro: vol_fila)
:       lda     etq_hi,x
        pha
        lda     etq_lo,x
        pha
        lda     etq_id,x
        tax
        jsr     txt_ptr
        pla
        tax
        pla
        jsr     ppu_dir
        jmp     cadm

        .segment "OPCOVL"

; ◀ ▶ sobre el idioma: el siguiente o el anterior (da la vuelta). Lo carga de LANG.BIN; si no se puede, el valor no
; cambia y se pide el aviso (opc_fallo) para el repintado.
opc_idioma:
        lda     opc_bits
        and     #%110000
        lsr
        lsr
        lsr
        lsr
        tax                             ; el idioma de ahora
        lda     opc_fresco
        lsr
        bcc     @menos
        inx                             ; ▶: el siguiente
        cpx     #3
        bcc     @pon
        ldx     #0
        beq     @pon
@menos: dex                             ; ◀: el anterior
        bpl     @pon
        ldx     #2
@pon:   stx     opc_nuevo
        lda     #1                      ; con éxito o sin él, idioma_cargar pudo pisar la zona de trabajo (el índice del
        sta     opc_idi_cambio          ; orden): al salir hay que volver a recorrer la carpeta
        txa
        jsr     idioma_cargar
        bcs     @falla
        lda     opc_nuevo
        asl
        asl
        asl
        asl
        sta     opc_tmp
        lda     opc_bits
        and     #%001111
        ora     opc_tmp
        sta     opc_bits
        rts
@falla: lda     #1
        sta     opc_fallo
        rts

; El aviso de que no se pudo cargar el idioma, en el lugar de la descripción (el idioma no tiene) y de la ayuda de la fila 26.
opc_aviso:
        en      FILA_D1
        ldx     #T_M0 + 2 * L_SINLANG
        jsr     txt_ptr
        jsr     cadena
        lda     #28
        jsr     rellena
        en      NT + 26 * 32 + 1
        ldx     #T_A0 + 2 * L_SINLANG
        jsr     txt_ptr
        jsr     cadena
        lda     #30
        jsr     rellena
        rts

        .segment "OPCOVL"

; ◀ (bit 1 de nuevos) o ▶ (bit 0) sobre la opción elegida (no el idioma: opc_idioma): el diagnóstico (bit 0, ▶ = Sí), los
; colores (bits 2-3) y el último juego (bit 1 al encender, bit 6 tras RESET: a 1 = No).
opc_cambia:
        lda     opc_sel
        cmp     #9
        bcs     @vol
        cmp     #2
        beq     @col
        bcc     @diag
        cmp     #5
        beq     @gg
        bcs     @fin
        ldx     #%0010                  ; 3: al encender (bit 1); 4: tras RESET (bit 6)
        cmp     #3
        beq     @u
        ldx     #%1000000
@u:     stx     opc_tmp
        lda     nuevos                  ; ▶ = Sí (el bit a 0), ◀ = No (el bit a 1)
        lsr
        lda     opc_tmp
        bcc     @un
        eor     #$FF
        and     opc_bits
        jmp     @st
@un:    ora     opc_bits
        bne     @st
@diag:  lda     nuevos                  ; ▶ = Sí (bit 0 a 1), ◀ = No
        lsr
        lda     opc_bits
        bcc     @dn
        ora     #%0001
        bne     @st
@dn:    and     #%11111110
@st:    sta     opc_bits
@fin:   rts
@gg:    lda     nuevos                  ; los trucos Game Genie (bit 7): ▶ = Sí (1), ◀ = No (0)
        lsr
        lda     opc_bits
        bcc     @gn
        ora     #%10000000
        bne     @st
@gn:    and     #%01111111
        sta     opc_bits
        rts
@vol:   tax                             ; página de volumen: el paso del chip (9-14), 0-8
        lda     nuevos
        lsr
        bcc     @vi
        lda     vol_reg-9,x             ; ▶ sube (tope en +4)
        cmp     #8
        bcs     @vi
        inc     vol_reg-9,x
@vi:    lda     nuevos
        and     #%00000010              ; ◀ baja (tope en -4)
        beq     @fin
        lda     vol_reg-9,x
        beq     @fin
        dec     vol_reg-9,x
        rts
@col:   lda     nuevos                  ; el tema (bits 2-3) da la vuelta: ▶ el siguiente, ◀ el anterior
        lsr
        lda     opc_bits
        bcc     @ci
        clc
        adc     #4
        jmp     @cm
@ci:    sec
        sbc     #4
@cm:    and     #%1100
        sta     opc_tmp
        lda     opc_bits
        and     #%1110011
        ora     opc_tmp
        jmp     @st

; El valor de la opción X; Volumen, Controles y Acerca de no tienen. X = 8-13: la fila de un chip de
; la página de volumen.
opc_val:
        cpx     #9
        bcc     :+
        jmp     vol_fila
:       cpx     #6
        bcs     @n
        lda     val_hi,x
        pha
        lda     val_lo,x
        pha
@n:     rts                             ; (con valor: salta a su rutina con este rts; sus -1 están en las tablas)

; El idioma: «◀ English ▶» (la flecha pegada al nombre).
opc_idi:
        en      FILA_IDI
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        lda     opc_bits
        and     #%110000
        lsr
        lsr
        lsr                             ; 2 x idioma: el nombre está en T_O_LEN + 2 x idioma
        clc
        adc     #T_O_LEN
        tax
        jsr     txt_ptr
        jsr     cadm
        jsr     cola
        rts

; El diagnóstico y el último juego (al encender y tras RESET), «◀ No ▶» o «◀ Sí ▶».
opc_diag:
        en      FILA_DV
        lda     opc_bits
        and     #1
        jmp     si_no
opc_ult:
        en      FILA_UL
        lda     opc_bits
        and     #2                      ; (bit 1 a 1 = No)
        eor     #2
        jmp     si_no
opc_ulr:
        en      FILA_UR
        lda     opc_bits
        and     #$40                    ; (bit 6 a 1 = No)
        eor     #$40
        jmp     si_no

; Los trucos Game Genie: «◀ No ▶» a la derecha de su etiqueta (la misma fila), en 8 columnas.
opc_gg:
        en      FILA_GG
        lda     opc_bits
        and     #$80
        sta     opc_tmp
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        ldx     #T_O_NO
        lda     opc_tmp
        beq     :+
        ldx     #T_O_SI
:       jsr     txt_ptr
        jsr     cadm
        ldx     #8
        jmp     cola_w
si_no:  pha
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        pla
        ldx     #T_O_NO
        cmp     #0
        beq     :+
        ldx     #T_O_SI
:       jsr     txt_ptr
        jsr     cadm
        jsr     cola
        rts

        .segment "OPCOVL"

; El tema: «◀ Clásico ▶» y sus tres colores en la paleta de la PPU (la vista previa).
opc_color:
        en      FILA_COL
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        lda     opc_bits
        and     #%1100
        lsr                             ; 2 x tema: el nombre está en T_O_T0 + 2 x tema
        clc
        adc     #T_O_T0
        tax
        jsr     txt_ptr
        jsr     cadm
        jsr     cola
        en      $3F00
        lda     opc_bits
        and     #%1100
        tax
        ldy     #4                      ; los cuatro colores (el 4.º: la línea de información, color 3)
@p:     lda     temas,x
        sta     PPUDATA
        inx
        dey
        bne     @p
        rts

        .segment "OPCOVL"

; La fila de la página de volumen del chip X (8-13: FDS, VRC6, VRC7, 5B, N163, MMC5; las filas 7, 9, ... 17, desde la columna 2):
; «FDS   ◀ -2 ▶  ===------» (el nombre, el paso con su signo y una barra de 9, cada uno en su columna fija).
vol_fila:
        stx     opc_c
        lda     vol_hi-9,x
        pha
        lda     vol_lo-9,x
        tax
        pla
        jsr     ppu_dir
        ldx     opc_c
        lda     vol_reg-9,x
        sta     opc_p
        txa
        asl
        sta     opc_tmp
        asl
        adc     opc_tmp
        tay                             ; 6 x X: su nombre (seis letras, con espacios)
        ldx     #6
@n:     lda     vol_nom-54,y
        jsr     pon
        iny
        dex
        bne     @n
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        ldx     #'+'
        lda     opc_p
        sec
        sbc     #4
        bcs     @pos
        eor     #$FF                    ; negativo: el valor absoluto (acarreo = 0: +1)
        adc     #1
        ldx     #'-'
@pos:   bne     @sig
        ldx     #0                      ; el 0, sin signo
@sig:   ora     #'0'
        pha
        ldy     #8                      ; (letras escritas en la fila: el nombre y «◀ »)
        txa
        beq     @s0
        jsr     pon
        iny
@s0:    pla
        jsr     pon
        iny
        jsr     espm
        lda     #C_CURSOR
        jsr     pon
        iny
        iny
        lda     #14                     ; la barra siempre en la misma columna
        jsr     rellena
        ldx     #0
@b:     lda     #C_BLOQUE
        cpx     opc_p
        bcc     @p
        beq     @p
        lda     #'-'
@p:     jsr     pon
        inx
        cpx     #9
        bne     @b
        tya
        clc
        adc     #9
        tay
        lda     #28
        jmp     rellena

opc_guardar:
        ldx     #3
@f:     lda     firma_opc,x
        sta     OPC,x
        dex
        bpl     @f
        lda     vol_reg
        sta     OPC+4
        clc
        adc     #$5A
        sta     OPC+5
        lda     opc_bits
        sta     OPC+6
        clc
        adc     #$A5
        sta     OPC+7
        lda     #$5A                    ; los seis pasos y su suma
        sta     opc_tmp
        ldx     #5
@v:     lda     vol_reg,x
        sta     OPC+8,x
        clc
        adc     opc_tmp
        sta     opc_tmp
        dex
        bpl     @v
        sta     OPC+14
        rts

; ------------------------------------------------------------------------------------------------ listas y tablas (en la ROM)
        .segment "OPCOVL"

; Etiquetas de las opciones: texto y dirección de la PPU (columna 1)
etq_id:     .byte   T_O_IDI, T_O_DIA, T_O_COL, T_O_ULE, T_O_ULR, T_O_GG, T_O_VOL, T_O_CTL, T_O_ACD
etq_hi:     .byte   >(NT + 6 * 32 + 1), >(NT + 9 * 32 + 1), >(NT + 12 * 32 + 1), >(NT + 15 * 32 + 1), >(NT + 18 * 32 + 1)
            .byte   >(NT + 20 * 32 + 1), >(NT + 21 * 32 + 1), >(NT + 22 * 32 + 1), >(NT + 23 * 32 + 1)
etq_lo:     .byte   <(NT + 6 * 32 + 1), <(NT + 9 * 32 + 1), <(NT + 12 * 32 + 1), <(NT + 15 * 32 + 1), <(NT + 18 * 32 + 1)
            .byte   <(NT + 20 * 32 + 1), <(NT + 21 * 32 + 1), <(NT + 22 * 32 + 1), <(NT + 23 * 32 + 1)
; REG_ROJA de cada opción elegida (15: las nueve y los seis chips): la fila de tiles de su etiqueta (más la siguiente: el valor) o
; la fila del chip (los trucos Game Genie llevan el valor en la misma fila que la etiqueta)
roja_reg:   .byte   6 | $40, 9 | $40, 12 | $40, 15 | $40, 18 | $40, 20, 21, 22, 23
            .byte   7, 9, 11, 13, 15, 17
; Rutinas que pintan el valor de las cinco primeras (menos 1: opc_val salta a ellas con un RTS)
val_lo:     .byte   <(opc_idi - 1), <(opc_diag - 1), <(opc_color - 1), <(opc_ult - 1), <(opc_ulr - 1), <(opc_gg - 1)
val_hi:     .byte   >(opc_idi - 1), >(opc_diag - 1), >(opc_color - 1), >(opc_ult - 1), >(opc_ulr - 1), >(opc_gg - 1)
; Descripción de la opción elegida, línea 1 y 2 ($FF = ninguna), de cada opción (14: las ocho y los seis chips)
desc:       .byte   $FF, $FF,  T_O_DN, $FF,  $FF, $FF,  T_O_UN, $FF,  T_O_URN, $FF,  T_O_GGN, $FF,  T_O_VD1, T_O_PAG,  T_O_PAG, $FF,  T_O_PAG, $FF
            .byte   $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF, $FF
; Página de volumen: dónde está la fila de cada chip (7, 9, ... 17, desde la columna 2) y su nombre (seis letras)
vol_hi:     .byte   >(NT + 7 * 32 + 2), >(NT + 9 * 32 + 2), >(NT + 11 * 32 + 2), >(NT + 13 * 32 + 2), >(NT + 15 * 32 + 2), >(NT + 17 * 32 + 2)
vol_lo:     .byte   <(NT + 7 * 32 + 2), <(NT + 9 * 32 + 2), <(NT + 11 * 32 + 2), <(NT + 13 * 32 + 2), <(NT + 15 * 32 + 2), <(NT + 17 * 32 + 2)
vol_nom:    .byte   "FDS   VRC6  VRC7  5B    N163  MMC5  "
; Páginas de Controles y Acerca de: lista de textos del idioma y lista de textos fijos
pag_tr_lo:  .byte   <regs_ctl, <regs_acd
pag_tr_hi:  .byte   >regs_ctl, >regs_acd
pag_fj_lo:  .byte   <fijos_ctl, <fijos_acd
pag_fj_hi:  .byte   >fijos_ctl, >fijos_acd

; Los textos de la pantalla de opciones que no cambian con la opción elegida
regs_opc:
        reg     T_O_TIT, FILA_ENC
        reg     T_O_A1,  NT + 26 * 32 + 1
        reg     T_O_A2,  NT + 27 * 32 + 1
        .byte   $FF

regs_vol:
        reg     T_O_VOL, FILA_ENC
        reg     T_O_VP1, NT + 21 * 32 + 1
        reg     T_O_VP2, NT + 22 * 32 + 1
        reg     T_O_A1,  NT + 26 * 32 + 1
        reg     T_O_A2,  NT + 27 * 32 + 1
        .byte   $FF

regs_ctl:
        reg     T_O_CTL, FILA_ENC
        reg     T_C_L,   NT + 6 * 32 + 1
        reg     T_C1,    NT + 7 * 32 + 2
        reg     T_C2,    NT + 8 * 32 + 2
        reg     T_C3,    NT + 9 * 32 + 2
        reg     T_C4,    NT + 10 * 32 + 2
        reg     T_C5,    NT + 11 * 32 + 2
        reg     T_C6,    NT + 12 * 32 + 2
        reg     T_C11,   NT + 13 * 32 + 2
        reg     T_C_J,   NT + 14 * 32 + 1
        reg     T_C7,    NT + 15 * 32 + 2
        reg     T_C8,    NT + 16 * 32 + 2
        reg     T_C9,    NT + 17 * 32 + 2
        reg     T_C10,   NT + 18 * 32 + 2
        reg     T_C_V,   NT + 27 * 32 + 1
        .byte   $FF
fijos_ctl:
        .byte   $FF

regs_acd:
        reg     T_D_TIT, FILA_ENC
        reg     T_D1,    NT + 7 * 32 + 1
        reg     T_D2,    NT + 8 * 32 + 1
        reg     T_D3,    NT + 10 * 32 + 1
        reg     T_D4,    NT + 12 * 32 + 1
        reg     T_D5,    NT + 14 * 32 + 1
        reg     T_D6,    NT + 19 * 32 + 1
        reg     T_C_V,   NT + 27 * 32 + 1
        .byte   $FF
fijos_acd:
        texto   NT + 6 * 32 + 1,        {"OpenFirmware N8 v", VERSION_OS}
        texto   NT + 11 * 32 + 2,       "Luisk Aycardi"
        texto   NT + 15 * 32 + 2,       "github.com/LuiskAycardi/"
        texto   NT + 16 * 32 + 2,       "OpenFirmware-EverDrive-N8-"
        texto   NT + 17 * 32 + 2,       "ChinaVersion"
        texto   NT + 20 * 32 + 2,       "ko-fi.com/luiskaycardi"
        .byte   $FF
