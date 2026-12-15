; mj_ovl.s — multijuego: ROMs de más de 512 KiB de PRG por trozos de 512 KiB: el mapper 228 (Action 52) con el 110.RBF
; y el COOLBOY (NES 2.0 268, hasta 32 MiB; Pocket Games 150 in 1 convertido con tools/multijuego/unif_a_nes.py) con el
; 111.RBF.
; GPL-3.0-or-later, código propio. Ver docs/multijuego.md y hdl/rtl/n8_os_iface.v («multijuego»).
;
; Va en la ranura del overlay 1 (OPCOVL, tras las opciones): entradas 1 (mj_inicial) y 2 (mj_recargar) de su tabla.
;
; mj_inicial (desde lanzar, con el 110.RBF ya configurado): guarda en ESTADO lo que hace falta para volver a leer la
; ROM (su primer clúster y los tamaños), copia la CHR entera y el trozo 0 de la PRG, escribe el reg 144 = 0 y deja
; l_prg16 = 32 (el reg 132 tapa 512 KiB). Acarreo = 1 y A = L_SD si falla.
;
; mj_recargar (desde principal, al volver de un juego con un trozo pendiente; la tarjeta y la FAT ya montadas): lee
; la ventana $5FF8-$5FFF de la FPGA, copia el trozo pedido a la SRAM PRG, escribe el reg 144 y vuelve al juego: reg 141 y
; reg 131 (el mapper del juego), en el 228 la escritura que eligió el banco otra vez (el 268 conserva sus registros en la
; FPGA), y salto a donde seguía (en la ROM, o en la RAM si el juego pidió el trozo desde ella: bit 7 de $5FF9) con la
; RAM de la CPU, A, X, Y, P y S como estaban (arranque.s guarda la RAM en el banco 9 de la PRG-RAM y los registros en
; e_*). Lo último corre desde la zona de trabajo (TRAB, $D5C0 desde la 1.3.0: no usa la RAM ni la pila, que se están devolviendo) y
; un trozo de 31 bytes en la pila del juego, por debajo de S (lo que hay ahí ya no lo usa el juego). Solo vuelve si algo
; falla (y entonces el OS enseña su menú como en cualquier vuelta).
;
; 112.RBF (MMC5 de más de 512 KiB de PRG o de CHR, hasta 1 MiB + 1 MiB): en lugar de trozos, una caché de bancos
; (docs/cache-bancos.md, mapper_mmc5.v con CACHE = 1). La SRAM tiene 32 huecos de 16 KiB de PRG y 64 de 8 KiB de CHR; la
; tabla de la FPGA (regs 145/146) dice en qué hueco está cada página. mj_inicial (c5_inicial) copia los primeros 512 KiB
; de cada una y la página 63 de la PRG (la de $5117 = $FF al encender) en el hueco 31. Cuando al juego le falta una
; página, la FPGA lo para y mj_recargar (c5_falta) elige un hueco con un reloj (se salta los que tienen el bit de uso
; encendido: $5FE0-$5FEB), saca de la tabla la página que había, copia la nueva y sigue el juego con su PPUCTRL ($5FFA).
; mj_validar (desde leer_cabecera) dice qué RBF juega una ROM grande: 110, 111, 112, 113 o 114 (l_grande), o L_TAM.
;
; El trozo k empieza en el byte 16 + k x 512 KiB del archivo (sector k x 1024, tras los 16 de la cabecera) y la CHR en
; el 16 + PRG (sector PRG / 512): se busca el sector recorriendo los tramos de clústeres y se copia con `bloque` de
; lanzar.s, que salta los 16 primeros bytes (saltar = 16) y lleva la cuenta de lo que falta.

        .setcpu "6502"
        .include "os.inc"

        .export mjo_inicial, mjo_recargar, mjo_validar
        .export mj_ok
        .import bloque, tramo_chr, prg_rest, chr_rest, saltar, banco_prg, banco_chr, l_prg16, l_chr8, r_ini, l_prg_hi
        .import l_grande, l_trainer
        .import e_a, e_x, e_y, e_s, e_p
        .importzp lz_dst, lz_bloques, l_mapper, l_n20
        .import tramo_ini, tramo_sig, tr_lba, tr_n, tr_fin, fat_desp, arch_ini
        .import sd_multi_ini, sd_parar, sd_base, en_juego
        .importzp sd_lba

REG_PRG   = 128
REG_TROZO = 144                 ; FPGA (110.RBF): trozo de 512 KiB cargado; borra lo pendiente
VENTANA   = $4800
MJ_VEN    = $5FF8               ; FPGA (110.RBF), modo OS: lo pendiente (n8_os_iface.v)
REG_MAPPER    = 131
REG_MAPPER_HI = 141
REG_RAM_BANCO = 129
T_RUT     = $D5C0               ; zona de trabajo (TRAB; el menú la rehace al entrar en la carpeta): la rutina final,
T_STUB    = $D640               ; el trozo que va a la pila del juego,
T_DEST    = $D670               ; su sitio (S - ST_LEN - 4, en la página $0100)
T_VEC     = $D672               ; y su dirección
REG_C_IDX = 145                 ; FPGA (112.RBF): índice de la tabla de la caché
REG_C_VAL = 146                 ; dato (bit 7 = cargada, bits 5-0 = hueco); el índice avanza solo
REG_C_REF = 147                 ; borrar los bits de uso
C5_REF    = $5FE0               ; los bits de uso (12 bytes: 4 de PRG y 8 de CHR), modo OS

        .segment "ESTADO"
mj_ok:      .res 1              ; 1 = lo de abajo es del último multijuego lanzado
mj_ini:     .res 4              ; primer clúster de la ROM
mj_prg16:   .res 2              ; PRG de la cabecera, en bancos de 16 KiB (hasta 4095)
mj_chr8:    .res 1              ; CHR, en bancos de 8 KiB (0 = CHR-RAM)
mj_mapper:  .res 1              ; reg 131 y reg 141 del juego (cabecera: mapper 7-0; byte 8 de NES 2.0)
mj_n20:     .res 1
c5_pag:     .res 96             ; 112: la página de cada hueco (0-31 PRG, 32-95 CHR con el bit 7; $FF = ninguna que sacar)
c5_mano:    .res 2              ; 112: el siguiente hueco del reloj (PRG, CHR)

        .segment "FDSBSS"
mj_salto:   .res 2              ; sectores del archivo que faltan por saltar hasta el primero que se copia
mj_n:       .res 3              ; sectores del tramo actual (24 bits: una ROM de 32 MiB seguida pasa de 65535)
mj_pedido:  .res 1
mj_ven:     .res 7              ; copia de $5FF9-$5FFF
c5_ref:     .res 12             ; copia de los bits de uso
c5_pagina:  .res 1
c5_hueco:   .res 1
c5_bit:     .res 1
c5_vueltas: .res 1
c5_i:       .res 1

        .segment "OPCOVL"

; ---------------------------------------------------------------------------------------------------- mj_inicial
mjo_inicial:
        ldx     #3
@c:     lda     r_ini,x
        sta     mj_ini,x
        dex
        bpl     @c
        lda     l_prg16
        sta     mj_prg16
        lda     l_prg_hi
        sta     mj_prg16+1
        lda     l_chr8
        sta     mj_chr8
        lda     l_mapper
        sta     mj_mapper
        lda     l_n20
        sta     mj_n20
        lda     #1
        sta     mj_ok
        jsr     c5_es                   ; con la caché (112, 113)
        bne     :+
        jmp     c5_inicial
:       lda     mj_chr8                 ; CHR-RAM (el COOLBOY): nada que copiar
        beq     @prg
        ; la CHR: sector PRG / 512 = prg16 x 32 (16 bits: con CHR-ROM, PRG de menos de 32 MiB)
        lda     mj_prg16+1
        sta     mj_salto+1
        lda     mj_prg16
        ldx     #5
@x32:   asl
        rol     mj_salto+1
        bcs     mj_err
        dex
        bne     @x32
        sta     mj_salto
        jsr     mj_nada
        lda     mj_chr8                 ; x 8192
        lsr
        ror     chr_rest+1
        lsr
        ror     chr_rest+1
        lsr
        ror     chr_rest+1
        sta     chr_rest+2
        lda     #1                      ; como lanzar: $0000-$0FFF = banco 0 y $1000-$1FFF = banco 1
        sta     banco_chr
        jsr     tramo_chr
        jsr     mj_copiar
        bcs     mj_err
@prg:   lda     #0
        jsr     mj_trozo                ; el trozo 0 de la PRG
        bcs     mj_err
        lda     #32
        sta     l_prg16
        clc
        rts
mj_err: lda     #L_SD
        sec
        rts

; Todo a cero salvo los 16 bytes de la cabecera que se saltan.
mj_nada:
        lda     #0
        sta     prg_rest
        sta     prg_rest+1
        sta     prg_rest+2
        sta     chr_rest
        sta     chr_rest+1
        sta     chr_rest+2
        sta     saltar+1
        lda     #16
        sta     saltar
        rts

; A = trozo: lo copia a la SRAM PRG (desde 0x00000) y escribe el reg 144. Acarreo = 1 si falla.
mj_trozo:
        sta     mj_pedido
        asl                             ; sector = trozo x 1024
        asl
        sta     mj_salto+1
        lda     #0
        sta     mj_salto
        jsr     mj_nada
        lda     #0                      ; bancos de 16 KiB que quedan desde este trozo (32 como mucho)
        sta     mj_n+1
        lda     mj_pedido
        ldx     #5
@x:     asl
        rol     mj_n+1
        dex
        bne     @x
        sta     mj_n                    ; (trozo x 32)
        lda     mj_prg16
        sec
        sbc     mj_n
        tax
        lda     mj_prg16+1
        sbc     mj_n+1
        bcc     @mal                    ; el trozo no existe
        bne     @32
        txa
        beq     @mal
        cmp     #33
        bcc     :+
@32:    lda     #32
:       tax                             ; prg_rest = bancos x 16384
        lsr
        lsr
        sta     prg_rest+2
        txa
        and     #3
        asl
        asl
        asl
        asl
        asl
        asl
        sta     prg_rest+1
        lda     #0
        sta     banco_prg               ; a la SRAM PRG desde 0x00000, por la ventana $4800
        sta     lz_dst
        lda     #>VENTANA
        sta     lz_dst+1
        ldx     #REG_PRG
        stx     REG_SEL
        lda     #0
        sta     REG_DAT
        jsr     mj_copiar
        bcs     @fin
        ldx     #REG_TROZO
        stx     REG_SEL
        lda     mj_pedido
        sta     REG_DAT
        clc
@fin:   rts
@mal:   sec
        rts

; Busca el sector mj_salto del archivo y copia desde ahí con `bloque` hasta que no falte nada (saltar, prg_rest y
; chr_rest a cero). Acarreo = 1 si falla.
mj_copiar:
        ldx     #3
@c:     lda     mj_ini,x
        sta     arch_ini,x
        dex
        bpl     @c
        jsr     tramo_ini
@tramo: jsr     tramo_sig
        bcc     :+
        jmp     @mal
:       lda     tr_n                    ; sectores del tramo = clústeres x sectores por clúster
        sta     mj_n
        lda     tr_n+1
        sta     mj_n+1
        lda     #0
        sta     mj_n+2
        ldx     fat_desp
        beq     @lba
@x:     asl     mj_n
        rol     mj_n+1
        rol     mj_n+2
        dex
        bne     @x
@lba:   lda     mj_n+2                  ; más de 65535 sectores: el primero que se copia está aquí seguro
        bne     @aqui
        lda     mj_salto                ; ¿el primer sector que se copia está en este tramo?
        cmp     mj_n
        lda     mj_salto+1
        sbc     mj_n+1
        bcc     @aqui
        sta     mj_salto+1              ; no: saltar el tramo entero
        lda     mj_salto
        sbc     mj_n
        sta     mj_salto
        lda     tr_fin
        beq     @tramo
        jmp     @mal
@aqui:  clc                             ; sí: empezar en tr_lba + mj_salto
        lda     tr_lba
        adc     mj_salto
        sta     sd_lba
        lda     tr_lba+1
        adc     mj_salto+1
        sta     sd_lba+1
        lda     tr_lba+2
        adc     #0
        sta     sd_lba+2
        lda     tr_lba+3
        adc     #0
        sta     sd_lba+3
        sec                             ; bloques = sectores del tramo desde ahí (como mucho 65535: con eso basta)
        lda     mj_n
        sbc     mj_salto
        sta     lz_bloques
        lda     mj_n+1
        sbc     mj_salto+1
        sta     lz_bloques+1
        lda     mj_n+2
        sbc     #0
        beq     :+
        lda     #$FF
        sta     lz_bloques
        sta     lz_bloques+1
:       lda     #0
        sta     mj_salto
        sta     mj_salto+1
        jsr     sd_multi_ini
        bcs     @mal
        lda     #2                      ; ráfaga y tarjeta seleccionada; el dato SPI en $4401
        sta     REG_SEL
        lda     sd_base
        ora     #%00000100
        sta     REG_DAT
        lda     #0
        sta     REG_SEL
@bloque:
        jsr     bloque
        bcs     @parar
        lda     saltar
        ora     saltar+1
        ora     prg_rest
        ora     prg_rest+1
        ora     prg_rest+2
        ora     chr_rest
        ora     chr_rest+1
        ora     chr_rest+2
        beq     @todo
        lda     lz_bloques
        bne     :+
        dec     lz_bloques+1
:       dec     lz_bloques
        lda     lz_bloques
        ora     lz_bloques+1
        bne     @bloque
        jsr     sd_parar
        lda     tr_fin
        bne     @mal
        jmp     @tramo
@todo:  jsr     sd_parar
        clc
        rts
@parar: jsr     sd_parar
@mal:   sec
        rts

; ---------------------------------------------------------------------------------------------------- mj_validar
; Desde leer_cabecera con una ROM grande (l_grande <> 0: PRG de más de 512 KiB o de más de 8 bits, o CHR de más de
; 512 KiB). Acarreo = 0 y l_grande = el RBF que la juega; acarreo = 1 y A = L_TAM si ninguno.
;   112: el MMC5 (iNES o NES 2.0 sin mapper alto) de hasta 1 MiB de PRG y 1 MiB de CHR
;   110: el 228 (iNES); 111: el 268 (NES 2.0); 114: el 45 (iNES; el menú del multijuego parcheado para pedir el trozo
;   desde la RAM, como el COOLBOY); los tres con 512 KiB de CHR como mucho
mjo_validar:
        lda     l_trainer               ; ninguno con «trainer»
        bne     @tam
        ldx     #113                    ; el 63 (Powerful 250-in-1): hasta 255 páginas de 16 KiB, CHR-RAM, con la caché
        lda     l_mapper
        cmp     #63
        bne     @m5
        lda     l_n20
        and     #$0F
        ora     l_prg_hi
        ora     l_chr8
        bne     @tam
        beq     @g
@m5:    ldx     #112
        cmp     #5
        bne     @mj
        lda     l_n20
        and     #$0F
        ora     l_prg_hi
        bne     @tam
        lda     l_prg16
        cmp     #65
        bcs     @tam
        lda     l_chr8
        cmp     #129
        bcc     @g
        bcs     @tam
@mj:    lda     l_chr8
        cmp     #65
        bcs     @tam
        ldx     #110
        lda     l_mapper
        cmp     #228
        beq     @g8
        ldx     #114                    ; el 45 (GA23C: Mario Party de 2 MiB y similares)
        cmp     #45
        beq     @g8
        ldx     #111
        cmp     #12
        bne     @tam
        lda     l_n20
        and     #$0F
        cmp     #1                      ; 268 = $10C
        bne     @tam
        beq     @g
@g8:    lda     l_n20
        and     #$0F
        bne     @tam
@g:     stx     l_grande
        clc
        rts
@tam:   lda     #L_TAM
        sec
        rts

; ---------------------------------------------------------------------------------------------------- 113: el 63
; La PRG (CHR-RAM): los primeros 512 KiB (páginas 0-31) en los huecos 0-31; la tabla, 0-31 en su hueco y el resto fuera.
c63_inicial:
        lda     #0
        sta     c5_mano
        sta     c5_mano+1
        jsr     mj_trozo
        bcc     :+
        jmp     mj_err
:       lda     #0
        jsr     c5_indice
        sta     c5_i
@t:     lda     c5_i
        cmp     #32
        bcs     @f
        ora     #$80
        bne     @w
@f:     lda     #0
@w:     ldx     c5_i
        cpx     #32
        bcs     :+
        pha
        txa
        sta     c5_pag,x
        pla
:       jsr     c5_tabla
        inc     c5_i
        bne     @t
        lda     #REG_C_REF              ; sin bits de uso
        sta     REG_SEL
        sta     REG_DAT
        lda     #32                     ; el reg 132 tapa lo que cabe en la SRAM
        sta     l_prg16
        clc
        rts

; ---------------------------------------------------------------------------------------------------- 112: caché
; A = valor de la tabla, al índice siguiente (el índice avanza solo)
c5_tabla:
        ldx     #REG_C_VAL
        stx     REG_SEL
        sta     REG_DAT
        rts
c5_indice:
        ldx     #REG_C_IDX
        stx     REG_SEL
        sta     REG_DAT
        rts

; Z = 1 si el juego va con la caché: el MMC5 (112.RBF) o el 63 (113.RBF)
c5_es:  lda     mj_mapper
        cmp     #5
        beq     :+
        cmp     #63
:       rts

c5_inicial:
        lda     mj_mapper               ; el 63: solo PRG (aparte)
        cmp     #63
        bne     :+
        jmp     c63_inicial
:       lda     #$FF                    ; ningún hueco con página que sacar
        ldx     #95
@v:     sta     c5_pag,x
        dex
        bpl     @v
        lda     #0
        sta     c5_mano
        sta     c5_mano+1
        ; ---- CHR: los primeros 512 KiB en los huecos 0-63
        lda     mj_chr8
        beq     @prg
        cmp     #65
        bcc     :+
        lda     #64
:       sta     c5_i                    ; bancos de 8 KiB que se copian
        lda     mj_prg16                ; desde el sector PRG / 512 = prg16 x 32
        jsr     c5_x32
        jsr     mj_nada
        lda     c5_i                    ; x 8192
        lsr
        ror     chr_rest+1
        lsr
        ror     chr_rest+1
        lsr
        ror     chr_rest+1
        sta     chr_rest+2
        lda     #1
        sta     banco_chr
        jsr     tramo_chr
        jsr     mj_copiar
        bcc     @prg
        jmp     mj_err
        ; ---- PRG: los primeros 512 KiB (trozo 0) y, si hay más, la página 63 en el hueco 31
@prg:   lda     #0
        jsr     mj_trozo
        bcc     :+
        jmp     mj_err
:       lda     mj_prg16
        cmp     #33
        bcc     @tabla
        lda     #63
        ldx     #31
        jsr     c5_cargar
        bcc     :+
        jmp     mj_err
:       ldx     #30
@pp:    txa
        sta     c5_pag,x
        dex
        bpl     @pp
        lda     #63
        sta     c5_pag+31
        ; ---- la tabla: PRG 0-63
@tabla: lda     #0
        jsr     c5_indice
        sta     c5_i
@tp:    lda     mj_prg16
        cmp     #33
        bcs     @tpg
        sec                             ; cabe entera: página & (bancos - 1), siempre cargada
        sbc     #1
        and     c5_i
        ora     #$80
        bne     @tpw
@tpg:   lda     c5_i                    ; grande: 0-30 en su hueco, 63 en el 31, el resto fuera
        cmp     #31
        bcc     @tpi
        cmp     #63
        bne     @tp0
        lda     #$9F
        bne     @tpw
@tp0:   lda     #0
        beq     @tpw
@tpi:   ora     #$80
@tpw:   jsr     c5_tabla
        inc     c5_i
        lda     c5_i
        cmp     #64
        bne     @tp
        ; ---- la tabla: CHR 0-127
        lda     #128
        jsr     c5_indice
        lda     #0
        sta     c5_i
@tc:    lda     mj_chr8
        beq     @tcr
        cmp     #65
        bcs     @tcg
        sec                             ; cabe entera
        sbc     #1
        and     c5_i
        ora     #$80
        bne     @tcw
@tcr:   lda     c5_i                    ; CHR-RAM: los huecos 0-63
        and     #63
        ora     #$80
        bne     @tcw
@tcg:   ldx     c5_i                    ; grande: 0-63 en su hueco, el resto fuera
        txa
        cmp     #64
        bcs     @tc0
        ora     #$80
        sta     c5_pag+32,x
        bne     @tcw
@tc0:   lda     #0
@tcw:   jsr     c5_tabla
        inc     c5_i
        bpl     @tc
        lda     #REG_C_REF              ; sin bits de uso
        sta     REG_SEL
        sta     REG_DAT
        lda     mj_prg16                ; los regs 132 y 133 tapan lo que cabe en la SRAM
        cmp     #33
        bcc     :+
        lda     #32
        sta     l_prg16
:       lda     mj_chr8
        cmp     #65
        bcc     :+
        lda     #64
        sta     l_chr8
:       clc
        rts

; mj_salto = A x 32 (A < 128)
c5_x32: ldx     #0
        stx     mj_salto+1
        ldx     #5
@x:     asl
        rol     mj_salto+1
        dex
        bne     @x
        sta     mj_salto
        rts

; A = página (bit 7 = CHR), X = hueco: la copia de la ROM a ese hueco. Una página más allá de la ROM es la que se repite
; (bancos & (tamaño - 1)). Acarreo = 1 si falla.
c5_cargar:
        stx     c5_hueco
        ldx     mj_mapper               ; el 63: todo PRG (páginas 0-255)
        cpx     #63
        beq     @prg
        cmp     #$80                    ; ¿CHR? (bit 7 de la página; stx no toca los indicadores)
        bcs     @chr
@prg:   sta     c5_pagina               ; página mod prg16 (el 63: 192 páginas, no es potencia de 2)
@mod:   cmp     mj_prg16
        bcc     :+
        sbc     mj_prg16
        bcs     @mod
:       jsr     c5_x32                  ; sector = página x 32
        jsr     mj_nada
        lda     #$40                    ; 16 KiB
        sta     prg_rest+1
        lda     c5_hueco                ; bancos de 2 KiB: hueco x 8
        asl
        asl
        asl
        sta     banco_prg
        ldx     #REG_PRG
        stx     REG_SEL
        sta     REG_DAT
        lda     #0
        sta     lz_dst
        lda     #>VENTANA
        sta     lz_dst+1
        jmp     mj_copiar
@chr:   and     #$7F                    ; sector = prg16 x 32 + página x 16
        sta     c5_pagina
        ldx     mj_chr8
        dex
        txa
        and     c5_pagina
        ldx     #0                      ; página x 16 (11 bits)
        stx     mj_n+1
        ldx     #4
@x16:   asl
        rol     mj_n+1
        dex
        bne     @x16
        sta     mj_n
        lda     mj_prg16
        jsr     c5_x32
        clc
        lda     mj_salto
        adc     mj_n
        sta     mj_salto
        lda     mj_salto+1
        adc     mj_n+1
        sta     mj_salto+1
        jsr     mj_nada
        lda     #$20                    ; 8 KiB
        sta     chr_rest+1
        lda     c5_hueco                ; bancos de 4 KiB de la PPU: hueco x 2 + 1 (tramo_chr: el anterior y este)
        asl
        ora     #1
        sta     banco_chr
        jsr     tramo_chr
        jmp     mj_copiar

; La página que falta ($5FF9, ya en mj_ven): un hueco con el reloj, fuera de la tabla lo que había, la copia y la tabla.
; Acarreo = 1 si falla.
c5_falta:
        ldx     #11                     ; los bits de uso
@r:     lda     C5_REF,x
        sta     c5_ref,x
        dex
        bpl     @r
        lda     #96                     ; como mucho dos vueltas del reloj
        sta     c5_vueltas
        ldy     #0                      ; Y = 0 PRG, 1 CHR (el 63: siempre PRG)
        lda     mj_mapper
        cmp     #63
        beq     @busca
        lda     mj_ven
        bpl     @busca
        iny
@busca: lda     c5_mano,y               ; el hueco candidato
        sta     c5_hueco
        clc                             ; la manecilla avanza
        adc     #1
        and     c5_mask,y
        sta     c5_mano,y
        lda     c5_hueco                ; su bit de uso: byte (4 x Y) + hueco / 8, bit hueco & 7
        and     #7
        tax
        lda     bits,x
        sta     c5_bit
        lda     c5_hueco
        lsr
        lsr
        lsr
        clc
        adc     c5_roff,y
        tax
        lda     c5_ref,x
        and     c5_bit
        beq     @libre
        dec     c5_vueltas
        bne     @busca
@libre: lda     c5_hueco                ; X = sitio en c5_pag
        clc
        adc     c5_poff,y
        sta     c5_i
        tax
        lda     c5_pag,x                ; la página de antes, fuera de la tabla
        cmp     #$FF
        beq     :+
        jsr     c5_indice
        lda     #0
        jsr     c5_tabla
:       lda     mj_ven
        ldx     c5_hueco
        jsr     c5_cargar
        bcs     @fin
        lda     mj_ven                  ; la nueva, en la tabla
        jsr     c5_indice
        lda     c5_hueco
        ora     #$80
        jsr     c5_tabla
        lda     mj_ven
        ldx     c5_i
        sta     c5_pag,x
        lda     #REG_C_REF              ; bits de uso a cero
        sta     REG_SEL
        sta     REG_DAT
        ldx     #REG_TROZO              ; nada pendiente
        stx     REG_SEL
        sta     REG_DAT
        clc
@fin:   rts

c5_mask: .byte 31, 63
c5_roff: .byte 0, 4
c5_poff: .byte 0, 32
bits:    .byte 1, 2, 4, 8, 16, 32, 64, 128

; ---------------------------------------------------------------------------------------------------- mj_recargar
mjo_recargar:
        lda     mj_ok
        beq     @mal
        ldx     #6                      ; la ventana de la FPGA ($5FF9-$5FFF) antes de tocar nada
@v:     lda     MJ_VEN+1,x
        sta     mj_ven,x
        dex
        bpl     @v
        jsr     c5_es
        bne     @trozo
        jsr     c5_falta                ; 112 y 113: la página que falta
        bcc     @sigue
        rts
@trozo: lda     mj_ven                  ; el trozo pedido (bit 7: pedido desde la RAM)
        and     #$3F
        ldx     mj_mapper               ; 114.RBF (el 45): el menú parcheado pide desde la RAM el trozo de cada juego,
        cpx     #45                     ; también el que ya está en la SRAM: entonces solo el reg 144 (borra lo
        bne     @copia                  ; pendiente), sin copiarlo otra vez
        cmp     mj_ven+6                ; ($5FFF: el trozo cargado)
        bne     @copia
        sta     mj_pedido
        ldx     #REG_TROZO
        stx     REG_SEL
        sta     REG_DAT
        jmp     @sigue
@copia: jsr     mj_trozo
        bcc     @sigue
@mal:   rts
@sigue: ldx     #REG_MAPPER_HI          ; el submapper y el mapper alto (la vuelta los borra); el reg 131, al final
        stx     REG_SEL
        lda     mj_n20
        sta     REG_DAT
        ldx     #(ST_LEN - 1)           ; el trozo de la pila, completo
@s:     lda     stub,x
        sta     T_STUB,x
        dex
        bpl     @s
        lda     mj_mapper
        sta     T_STUB + (st_map - stub)
        lda     mj_mapper               ; el 228 (110.RBF): la escritura que eligió el banco; el 268 y el MMC5 no la
        cmp     #228                    ; necesitan (se queda la de $4017 de la plantilla)
        bne     @ctrl
        lda     mj_ven+1
        sta     T_STUB + (st_dir - stub)
        lda     mj_ven+2
        sta     T_STUB + (st_dir - stub) + 1
        lda     mj_ven+3
        sta     T_STUB + (st_dato - stub)
@ctrl:  jsr     c5_es                   ; con la caché (112, 113): su PPUCTRL ($5FFA; con la NMI) y su PPUMASK; los
        bne     :+                      ; demás, 0 como hasta ahora
        lda     mj_ven+1
        sta     T_STUB + (st_ctrl - stub)
        lda     mj_ven+2
        sta     T_STUB + (st_mask - stub)
        lda     #<(st_vb - (st_esp + 1))
        sta     T_STUB + (st_esp - stub)
:       lda     mj_ven+4                ; por donde seguía el juego ($8000-$FFFF; en la RAM, tal cual)
        sta     T_STUB + (st_pc - stub)
        lda     mj_ven+5
        sta     T_STUB + (st_pc - stub) + 1
        lda     e_s                     ; los registros del juego
        sta     T_STUB + (st_s - stub)
        lda     e_p
        sta     T_STUB + (st_p - stub)
        lda     e_a
        sta     T_STUB + (st_a - stub)
        lda     e_x
        sta     T_STUB + (st_x - stub)
        lda     e_y
        sta     T_STUB + (st_y - stub)
        lda     e_s                     ; el trozo acaba en $0100 + S - 5: el pha de dentro escribe en $0100 + S y una NMI
        sec                             ; justo tras el PPUCTRL guarda 3 bytes por debajo sin pisarlo
        sbc     #(ST_LEN + 4)
        bcs     :+
        lda     #0                      ; (pila casi llena: no pasa en los juegos medidos)
:       sta     T_DEST
        sta     T_VEC
        lda     #$01
        sta     T_VEC+1
        ldx     #(RUT_LEN - 1)          ; la rutina final, a la zona de trabajo
@r:     lda     rutina,x
        sta     T_RUT,x
        dex
        bpl     @r
        lda     #1
        sta     en_juego                ; un RESET en el juego vuelve al menú como siempre
        jmp     T_RUT

; Corre en T_RUT (solo direcciones fijas: se puede copiar): la RAM del juego desde el banco 9, el trozo a su pila y salto.
rutina: lda     #REG_RAM_BANCO
        sta     REG_SEL
        lda     #9
        sta     REG_DAT
        ldx     #0
@r:     lda     $6000,x
        sta     a:$0000,x
        lda     $6100,x
        sta     $0100,x
        lda     $6200,x
        sta     $0200,x
        lda     $6300,x
        sta     $0300,x
        lda     $6400,x
        sta     $0400,x
        lda     $6500,x
        sta     $0500,x
        lda     $6600,x
        sta     $0600,x
        lda     $6700,x
        sta     $0700,x
        inx
        bne     @r
        ldx     T_DEST
        ldy     #0
@s:     lda     T_STUB,y
        sta     $0100,x
        inx
        iny
        cpy     #ST_LEN
        bne     @s
        lda     #REG_MAPPER
        sta     REG_SEL
        jmp     (T_VEC)
rutina_fin:
RUT_LEN = rutina_fin - rutina

; Plantilla del trozo que va a la pila del juego (T_STUB): reg 131 = el mapper (desde aquí $8000-$FFFF es el juego), la
; escritura del 228, los registros y el salto.
stub:
st_map = * + 1
        lda     #0
        sta     REG_DAT
        lda     #$FF
        sta     $4017                   ; APU: sin IRQ de la secuencia
st_dato = * + 1
        lda     #$FF
st_dir = * + 1
        sta     $4017
st_s = * + 1
        ldx     #$FD
        txs
st_p = * + 1
        lda     #0
        pha
st_vb:  bit     PPUSTATUS               ; sin VBlank pendiente: la NMI (si el PPUCTRL la enciende) no entra ya; el MMC5
st_esp = * + 1                          ; espera además al comienzo del VBlank (bpl st_vb): el juego sigue con un
        bpl     * + 2                   ; fotograma entero por delante y sin otra NMI encima (los demás: bpl +0)
st_mask = * + 1                         ; el MMC5: su PPUMASK ($5FFB); los demás, 0 como hasta ahora
        lda     #0
        sta     PPUMASK
st_ctrl = * + 1
        lda     #0
        sta     PPUCTRL
st_a = * + 1
        lda     #0
st_x = * + 1
        ldx     #0
st_y = * + 1
        ldy     #0
        plp
st_pc = * + 1
        jmp     $8000
stub_fin:
ST_LEN = stub_fin - stub
.assert T_STUB + ST_LEN <= T_DEST, error, "T_STUB pisa T_DEST"
.assert T_RUT + RUT_LEN <= T_STUB, error, "la rutina pisa T_STUB"
