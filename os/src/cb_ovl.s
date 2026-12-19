; cb_ovl.s — COOLBOY / MINDKIDS (NES 2.0 268, 111.RBF): los lanzadores de los multijuegos que leen los gráficos desde la
; RAM, arreglados en la SRAM (no en el archivo) al cargar el trozo 0. GPL-3.0-or-later, código propio.
;
; Por qué. El menú de estos multijuegos copia un lanzador a la RAM de la CPU que escribe los registros de fuera (X0-X3)
; y copia la CHR-RAM leyendo la ROM ($8000-$BFFF) desde la RAM: son lecturas de datos, y si van a otro trozo de 512 KiB
; la FPGA no puede volver al OS (solo lo hace con un opcode). Hasta la 1.3.0.46 había que convertir la ROM en el PC
; (tools/multijuego/unif_a_nes.py, la Pocket Games); ahora el OS lo hace en la SRAM con la ROM tal cual. El arreglo hace
; que el lanzador pida el trozo antes de leerlo: escribe la vuelta en $5FF2/$5FF3 y $5FF1 (la FPGA pasa al modo OS),
; salta por JMP ($FFFC) y el OS carga el trozo de $8000 y sigue en la vuelta (mj_recargar, «petición desde la RAM»).
;
; Dos lanzadores, reconocidos por sus bytes (si no coinciden, no se toca nada; una ROM ya convertida tampoco):
;   - cb_cluster: el de los multijuegos de armar de clusterrr.com (3-in-1 Mario, submapper 1 o 0). El menú copia
;     $C600-$C7FF a $0600-$07FF. Antes de cada bloque de 8 KiB de la CHR (JSR $071F en $06E0) una ayuda en $0780 (el
;     hueco a $FF del final de la copia) pide el trozo si X0/X1 cambiaron (la rutina de $071F los deja en $07D0/$07D1 en
;     vez de en los registros, y la ayuda los escribe). Antes de saltar al juego (JMP $07E0, que borra la RAM y hace
;     JMP ($FFFC): el vector también es una lectura de datos) pide el trozo del juego con la vuelta en $07E0.
;   - cb_pocket: el de la Pocket Games 150 in 1 (UNIF COOLBOY): lo mismo que unif_a_nes.py, en la SRAM.
;
; Va en la ranura de las opciones (OVL_OPC, entrada 1: cabe; la del multijuego está llena): mj_trozo (mj_ovl.s), tras
; copiar el trozo 0, llama a mj_cb (overlay.s), que carga esta ranura, llama a cb_parche y vuelve a cargar la del
; multijuego. Corre con el banco 8 en $6000 y la SRAM PRG por la ventana $4800 (reg 128, unidades de 2 KiB): el trozo 0
; está desde 0x00000 y $C000-$FFFF del encendido son sus unidades $F8-$FF.

        .setcpu "6502"
        .include "os.inc"

        .export cb_parche
        .import mj_mapper, mj_n20

REG_PRG = 128
VENTANA = $4800

        .segment "ZEROPAGE"
cb_t:   .res 2                  ; la lista
cb_v:   .res 2                  ; la ventana del byte

        .segment "FDSBSS"
cb_base: .res 2                 ; las direcciones de la lista son relativas a esta
cb_dir:  .res 2
cb_n:    .res 1
cb_modo: .res 1                 ; 0 = comparar, 1 = escribir
cb_p:    .res 2                 ; cb_pocket: dónde se busca
cb_x:    .res 1                 ; cb_cluster: el byte alto de X0/X1 ($50 con el submapper 1, $60 con el 0)

        .segment "OPCOVL"

; Con el trozo 0 de un 268 ya en la SRAM: los dos lanzadores conocidos. Otro mapper o nada reconocido: sin cambios.
cb_parche:
        lda     mj_mapper               ; 268 = $10C: mapper 7-0 = $0C, bits 11-8 (mj_n20 3-0) = 1
        cmp     #$0C
        bne     @fin
        lda     mj_n20
        and     #$0F
        cmp     #1
        bne     @fin
        jsr     cb_cluster
        jsr     cb_pocket
@fin:   clc
        rts

; ------------------------------------------------------------------ clusterrr.com
cb_cluster:
        lda     #$00
        sta     cb_base
        lda     #$C6
        sta     cb_base+1
        lda     #0
        sta     cb_modo
        lda     #<cl_chk
        ldx     #>cl_chk
        jsr     cb_lista
        bne     @no
        lda     #$43                    ; STA X0 ($C741: 8D 00 hh) y STA X1 ($C764: 8D 01 hh), hh = $50 o $60
        ldx     #$C7
        jsr     cb_byte
        sta     cb_x
        cmp     #$50
        beq     :+
        cmp     #$60
        bne     @no
:       lda     #$66
        ldx     #$C7
        jsr     cb_byte
        cmp     cb_x
        bne     @no
        lda     #$79                    ; el hueco de la ayuda y sus datos ($0779-$07DF), a $FF
        ldx     #$C7
        ldy     #$67
        jsr     cb_ff
        bne     @no
        lda     cb_x
        sta     cl_ayu + (cl_x0 - cl_ayuda)
        sta     cl_ayu + (cl_x1 - cl_ayuda)
        sta     cl_ayu + (cl_h0 - cl_ayuda)
        sta     cl_ayu + (cl_h1 - cl_ayuda)
        sta     cl_ayu + (cl_h2 - cl_ayuda)
        sta     cl_ayu + (cl_h3 - cl_ayuda)
        inc     cb_modo
        lda     #<cl_esc
        ldx     #>cl_esc
        jsr     cb_lista
@no:    rts

; ------------------------------------------------------------------ Pocket Games
; El bucle que copia el lanzador: LDX #0 / LDA lanz,X / STA $0200,X / INX / BNE / JMP $0200, en $C000-$FFFF.
cb_pocket:
        lda     #$00
        sta     cb_p
        lda     #$C0
        sta     cb_p+1
        lda     #0
        sta     cb_modo
@bus:   lda     cb_p                    ; (primero el LDX #0, rápido)
        ldx     cb_p+1
        jsr     cb_byte
        cmp     #$A2
        bne     @sig
        lda     cb_p
        sta     cb_base
        lda     cb_p+1
        sta     cb_base+1
        lda     #<pk_buc
        ldx     #>pk_buc
        jsr     cb_lista
        beq     @si
@sig:   inc     cb_p
        bne     @bus
        inc     cb_p+1
        lda     cb_p+1
        cmp     #$FF                    ; hasta $FEFF (detrás, los vectores y el sitio del arreglo)
        bne     @bus
        rts
@si:    lda     cb_p                    ; el lanzador: LDA lanz,X (+3 y +4)
        clc
        adc     #3
        ldx     cb_p+1
        bcc     :+
        inx
:       jsr     cb_byte
        sta     cb_base
        lda     cb_p
        clc
        adc     #4
        ldx     cb_p+1
        bcc     :+
        inx
:       jsr     cb_byte
        sta     cb_base+1
        cmp     #$C0                    ; el lanzador, en $C000-$FFFF
        bcc     @no
        lda     #<pk_lan
        ldx     #>pk_lan
        jsr     cb_lista
        bne     @no
        lda     #$60                    ; $FF60-$FFF9, a cero
        ldx     #$FF
        ldy     #$9A
        jsr     cb_cero
        bne     @no
        inc     cb_modo
        lda     #$60
        sta     cb_base
        lda     #$FF
        sta     cb_base+1
        lda     #<pk_esc
        ldx     #>pk_esc
        jsr     cb_lista
        lda     cb_p                    ; el JMP $0200 del menú -> JMP $FF60
        sta     cb_base
        lda     cb_p+1
        sta     cb_base+1
        lda     #<pk_jmp
        ldx     #>pk_jmp
        jsr     cb_lista
@no:    rts

; ------------------------------------------------------------------ la SRAM del trozo 0
; A/X = dirección del encendido ($C000-$FFFF): la ventana (cb_v) y el reg 128.
cb_ven:
        sta     cb_v
        txa
        and     #$07
        ora     #>VENTANA
        sta     cb_v+1
        txa
        lsr
        lsr
        lsr
        clc
        adc     #($F8 - $18)
        ldx     #REG_PRG
        stx     REG_SEL
        sta     REG_DAT
        rts

; A/X = dirección: A = el byte (Y = 0)
cb_byte:
        jsr     cb_ven
        ldy     #0
        lda     (cb_v),y
        rts

; A/X = dirección, Y = cuántos: Z = 1 si todos son $FF (cb_ff) o 0 (cb_cero)
cb_ff:  pha
        lda     #$FF
        bne     cb_rell
cb_cero:
        pha
        lda     #$00
cb_rell:
        sta     cb_modo                 ; (de paso: luego se pone otra vez)
        sty     cb_n
        pla
        sta     cb_dir
        stx     cb_dir+1
@b:     lda     cb_dir
        ldx     cb_dir+1
        jsr     cb_byte
        cmp     cb_modo
        bne     @fin
        inc     cb_dir
        bne     :+
        inc     cb_dir+1
:       dec     cb_n
        bne     @b
@fin:   php
        lda     #0
        sta     cb_modo
        plp
        rts

; A/X = una lista: entradas (desplazamiento desde cb_base, 2 bytes; n; n bytes), acaba con n = 0. cb_modo = 0:
; comparar (Z = 1 si todo coincide); 1: escribir.
cb_lista:
        sta     cb_t
        stx     cb_t+1
@ent:   ldy     #2
        lda     (cb_t),y
        beq     @ok
        sta     cb_n
        ldy     #0
        lda     (cb_t),y
        clc
        adc     cb_base
        sta     cb_dir
        iny
        lda     (cb_t),y
        adc     cb_base+1
        sta     cb_dir+1
        lda     cb_t
        clc
        adc     #3
        sta     cb_t
        bcc     @b
        inc     cb_t+1
@b:     lda     cb_dir
        ldx     cb_dir+1
        jsr     cb_ven
        ldy     #0
        lda     (cb_t),y
        ldx     cb_modo
        beq     @cmp
        sta     (cb_v),y
        jmp     @sig
@cmp:   cmp     (cb_v),y
        bne     @no
@sig:   inc     cb_t
        bne     :+
        inc     cb_t+1
:       inc     cb_dir
        bne     :+
        inc     cb_dir+1
:       dec     cb_n
        bne     @b
        beq     @ent
@ok:    lda     #0
        rts
@no:    lda     #1
        rts

; ------------------------------------------------------------------ los datos
; clusterrr.com: el lanzador (en la ROM desde $C600; corre en $0600)
cl_chk: .word   $00E0
        .byte   3, $20, $1F, $07                                ; JSR $071F (X0-X3 de un bloque de la CHR)
        .word   $011F
        .byte   9, $A9, $00, $8D, $01, $A0, $A5, $5F, $29, $38  ; la rutina de $071F
        .word   $0141
        .byte   2, $8D, $00                                     ; STA X0
        .word   $0164
        .byte   2, $8D, $01                                     ; STA X1
        .word   $00A8
        .byte   3, $4C, $E0, $07                                ; JMP $07E0 (al juego)
        .word   $0110
        .byte   4, $A9, $00, $8D, $00                           ; $0710: X0-X3 a 0 y RTS (fin de la copia de la CHR)
        .word   $011E
        .byte   1, $60
        .word   $01E0
        .byte   10, $A9, $00, $85, $00, $85, $01, $A0, $02, $A2, $07   ; $07E0: borra la RAM
        .word   $01FB
        .byte   3, $6C, $FC, $FF                                ; JMP ($FFFC)
        .word   0
        .byte   0
cl_esc: .word   $0179
        .byte   4, $FF, $FF, $FF, $FF                           ; $0779-$077C: X0, X1 y los últimos pedidos
        .word   $0180
        .byte   cl_fin - cl_ayuda
cl_ayu:
cl_ayuda:                                                       ; en $0780
        .byte   $20, $1F, $07                                   ; JSR $071F: X2, X3; X0 y X1 a $0779/$077A
        .byte   $AD, $79, $07, $8D, $00
cl_x0:  .byte   $50                                             ; X0
        .byte   $AD, $7A, $07, $8D, $01
cl_x1:  .byte   $50                                             ; X1
        .byte   $AD, $79, $07, $CD, $7B, $07, $D0, $08          ; ¿cambiaron? (los últimos pedidos: $077B/$077C)
        .byte   $AD, $7A, $07, $CD, $7C, $07, $F0, $1C
        .byte   $AD, $79, $07, $8D, $7B, $07, $AD, $7A, $07, $8D, $7C, $07
        .byte   $A9, $BB, $8D, $F2, $5F, $A9, $07, $8D, $F3, $5F ; $07AB: la vuelta en $07BB (el RTS)
        .byte   $8D, $F1, $5F, $6C, $FC, $FF                     ; $5FF1: el OS carga el trozo de $8000
        .byte   $60                                             ; $07BB: RTS
        .byte   $A9, $E0, $8D, $F2, $5F, $A9, $07, $8D, $F3, $5F ; $07BC: el trozo del juego, con la vuelta en $07E0
        .byte   $8D, $F1, $5F, $6C, $FC, $FF
        ; $07CC (desde $0710, el final de la copia de la CHR): X0-X3 a 0 como el original y, en lugar de volver al
        ; menú por una falta (en la consola la FPGA no la apunta bien tras una petición), pide el trozo del menú
        ; desde la RAM y vuelve por el RTS de $07BB. $077B = 0: el siguiente bloque vuelve a pedir su trozo.
        .byte   $A9, $00, $8D, $00
cl_h0:  .byte   $50
        .byte   $8D, $01
cl_h1:  .byte   $50
        .byte   $8D, $02
cl_h2:  .byte   $50
        .byte   $8D, $03
cl_h3:  .byte   $50
        .byte   $8D, $7B, $07, $4C, $AB, $07
cl_fin:
        .word   $0110
        .byte   3, $4C, $CC, $07                                ; $0710: JMP $07CC
        .word   $00E0
        .byte   3, $20, $80, $07                                ; JSR $0780
        .word   $0141
        .byte   3, $8D, $79, $07                                ; X0 -> $0779
        .word   $0164
        .byte   3, $8D, $7A, $07                                ; X1 -> $077A
        .word   $00A8
        .byte   3, $4C, $BC, $07                                ; JMP $07BC
        .word   0
        .byte   0
        .assert cl_fin - cl_ayuda = $60, error, "la ayuda de clusterrr: $0780-$07DF"

; Pocket Games: el bucle que copia el lanzador, y el lanzador (unif_a_nes.py)
pk_buc: .word   0
        .byte   3, $A2, $00, $BD
        .word   5
        .byte   9, $9D, $00, $02, $E8, $D0, $F7, $4C, $00, $02
        .word   0
        .byte   0
pk_lan: .word   $00
        .byte   6, $AD, $14, $01, $8D, $00, $60
        .word   $1D
        .byte   15, $A9, $06, $8D, $00, $80, $AD, $1C, $01, $18, $6D, $11, $01, $8D, $01, $80
        .word   $77
        .byte   5, $B1, $C3, $8D, $07, $20
        .word   $E3
        .byte   4, $4C, $00, $01, $60
        .word   0
        .byte   0
pk_esc: .word   0                                               ; en $FF60: `instalar` y la ayuda
        .byte   55
        .byte   $A2, $18, $BD, $7E, $FF, $9D, $E7, $02, $CA, $10, $F7   ; copia la ayuda a $02E7
        .byte   $A9, $20, $8D, $29, $02, $A9, $E7, $8D, $2A, $02, $A9, $02, $8D, $2B, $02   ; $0229 = JSR $02E7
        .byte   $4C, $00, $02, $EA                              ; JMP $0200
        .byte   $8D, $01, $80, $AD, $11, $01, $D0, $10          ; la ayuda ($02E7): STA $8001; primera vuelta?
        .byte   $A9, $FF, $8D, $F2, $5F, $A9, $02, $8D, $F3, $5F, $8D, $F1, $5F, $6C, $FC, $FF, $60
        .word   0
        .byte   0
pk_jmp: .word   12
        .byte   2, $60, $FF                                     ; JMP $0200 -> JMP $FF60
        .word   0
        .byte   0

; ================================================================== MJLOG.TXT: el registro de la FPGA (diagnóstico)
; Desde principal, antes de mj_recargar (mj_log de overlay.s carga esta ranura). Con un 268 en el 111.RBF (1.3.0.54):
; la FPGA guarda los últimos 64 ciclos de la CPU del juego antes de cada vuelta al OS (mj_log.v, $5FE0-$5FE2). Se
; escriben, junto con la ventana $5FF9-$5FFF, en el primer sector libre de EDFC/MJLOG.TXT: un archivo de tamaño fijo
; que trae el paquete (relleno de espacios; un sector libre empieza por espacio). Sin el archivo, si no es seguido en
; la tarjeta o si está lleno, no se hace nada. Solo se escriben sectores del archivo: ni la FAT ni la carpeta.
        .export mjl_anotar
        .import abrir_edfc, dir_buscar, arch_abrir, arch_contiguo, arch_lba, arch_tam, leer_sector, grabar_sector
        .import sector
        .importzp nombre, sd_lba

        .segment "ZEROPAGE"
lg_p:   .res 2                  ; dónde se escribe en `sector`

        .segment "FDSBSS"
lg_base: .res 4                 ; primer sector del archivo
lg_n:   .res 2                  ; sectores del archivo
lg_k:   .res 2                  ; el sector que se mira / escribe
lg_pos: .res 2                  ; pista: el primer sector libre (vale si lg_ck = lg_pos ^ $5A y lg_b0 = lg_base)
lg_ck:  .res 1
lg_b0:  .res 1
lg_ven: .res 7                  ; $5FF9-$5FFF
lg_i:   .res 1

        .segment "OPCOVL"
lg_rts: rts
mjl_anotar:
        lda     mj_mapper               ; solo el 268 (el 111.RBF lleva el registro)
        cmp     #$0C
        bne     lg_rts
        lda     mj_n20
        and     #$0F
        cmp     #1
        bne     lg_rts
        ldx     #6
:       lda     $5FF9,x
        sta     lg_ven,x
        dex
        bpl     :-
        jsr     abrir_edfc
        bcs     lg_rts
        lda     #<n_mjlog
        sta     nombre
        lda     #>n_mjlog
        sta     nombre+1
        jsr     dir_buscar
        bcs     lg_rts
        jsr     arch_abrir
        jsr     arch_contiguo
        bcs     lg_rts
        ldx     #3
:       lda     arch_lba,x
        sta     lg_base,x
        dex
        bpl     :-
        lda     arch_tam+2              ; sectores = tamaño / 512 (hasta 65535)
        lsr
        lda     arch_tam+1
        ror
        sta     lg_n
        lda     arch_tam+3
        lsr
        lda     arch_tam+2
        ror
        sta     lg_n+1
        lda     arch_tam+3
        cmp     #2
        bcc     :+
        lda     #$FF                    ; (32 MiB o más: 65535 sectores)
        sta     lg_n
        sta     lg_n+1
:       lda     lg_n
        ora     lg_n+1
        beq     @fin
        ; ¿la pista vale?
        lda     lg_pos
        eor     lg_pos+1
        eor     #$5A
        cmp     lg_ck
        bne     @cero
        lda     lg_b0
        cmp     lg_base
        bne     @cero
        lda     lg_pos
        sta     lg_k
        lda     lg_pos+1
        sta     lg_k+1
        jmp     @busca
@cero:  lda     #0
        sta     lg_k
        sta     lg_k+1
@busca: lda     lg_k+1                  ; ¿lleno?
        cmp     lg_n+1
        bcc     :+
        bne     @fin
        lda     lg_k
        cmp     lg_n
        bcs     @fin
:       jsr     lg_lba
        jsr     leer_sector
        bcs     @fin
        lda     sector
        cmp     #' '
        beq     @libre
        inc     lg_k
        bne     @busca
        inc     lg_k+1
        jmp     @busca
@fin:   rts

@libre: lda     #<sector                ; el sector entero a espacios
        sta     lg_p
        lda     #>sector
        sta     lg_p+1
        ldy     #0
        lda     #' '
:       sta     sector,y
        sta     sector+256,y
        iny
        bne     :-
        lda     #'#'                    ; "#kkkk PETICION|FALTA    pedido=tt cargado=tt pc=hhhh"
        jsr     lg_c
        lda     lg_k+1
        jsr     lg_hex
        lda     lg_k
        jsr     lg_hex
        lda     #' '
        jsr     lg_c
        ldx     #0
        lda     lg_ven
        bpl     :+
        ldx     #(t_pet - t_falta)
:       lda     t_falta,x
        beq     :+
        jsr     lg_c
        inx
        bne     :-
:       ldx     #0
:       lda     t_ped,x
        beq     :+
        jsr     lg_c
        inx
        bne     :-
:       lda     lg_ven
        and     #$3F
        jsr     lg_hex
        ldx     #0
:       lda     t_car,x
        beq     :+
        jsr     lg_c
        inx
        bne     :-
:       lda     lg_ven+6
        jsr     lg_hex
        ldx     #0
:       lda     t_pc,x
        beq     :+
        jsr     lg_c
        inx
        bne     :-
:       lda     lg_ven+5
        jsr     lg_hex
        lda     lg_ven+4
        jsr     lg_hex
        jsr     lg_nl
        sta     $5FE0                   ; el registro desde la entrada más antigua
        lda     #0
        sta     lg_i
@ent:   lda     $5FE1                   ; "aaaaL " o "aaaaE ", 8 por línea
        jsr     lg_hex
        lda     $5FE0
        jsr     lg_hex
        lda     $5FE2                   ; (y pasa a la siguiente)
        lsr
        lda     #'L'
        bcc     :+
        lda     #'E'
:       jsr     lg_c
        lda     #' '
        jsr     lg_c
        inc     lg_i
        lda     lg_i
        and     #7
        bne     :+
        jsr     lg_nl
:       lda     lg_i
        cmp     #64
        bne     @ent
        lda     #13                     ; el final del sector: CR LF
        sta     sector+510
        lda     #10
        sta     sector+511
        jsr     lg_lba
        jsr     grabar_sector
        bcs     @fin2
        lda     lg_k                    ; la pista: el siguiente
        clc
        adc     #1
        sta     lg_pos
        lda     lg_k+1
        adc     #0
        sta     lg_pos+1
        eor     lg_pos
        eor     #$5A
        sta     lg_ck
        lda     lg_base
        sta     lg_b0
@fin2:  rts

lg_lba: lda     lg_base                 ; sd_lba = lg_base + lg_k
        clc
        adc     lg_k
        sta     sd_lba
        lda     lg_base+1
        adc     lg_k+1
        sta     sd_lba+1
        lda     lg_base+2
        adc     #0
        sta     sd_lba+2
        lda     lg_base+3
        adc     #0
        sta     sd_lba+3
        rts

lg_nl:  lda     #13
        jsr     lg_c
        lda     #10
lg_c:   ldy     #0                      ; un carácter en `sector` (conserva X)
        sta     (lg_p),y
        inc     lg_p
        bne     :+
        inc     lg_p+1
:       rts

lg_hex: pha
        lsr
        lsr
        lsr
        lsr
        jsr     :+
        pla
        and     #$0F
:       cmp     #10
        bcc     :+
        adc     #('A' - 10 - 1)         ; (acarreo = 1)
        jmp     lg_c
:       adc     #'0'
        jmp     lg_c

n_mjlog: .byte  "MJLOG   TXT"
t_falta: .byte  "FALTA   ", 0
t_pet:   .byte  "PETICION", 0
t_ped:   .byte  " pedido=", 0
t_car:   .byte  " cargado=", 0
t_pc:    .byte  " pc=", 0
