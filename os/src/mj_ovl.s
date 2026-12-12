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
; e_*). Lo último corre desde la zona de trabajo (TRAB, $D500: no usa la RAM ni la pila, que se están devolviendo) y
; un trozo de 31 bytes en la pila del juego, por debajo de S (lo que hay ahí ya no lo usa el juego). Solo vuelve si algo
; falla (y entonces el OS enseña su menú como en cualquier vuelta).
;
; El trozo k empieza en el byte 16 + k x 512 KiB del archivo (sector k x 1024, tras los 16 de la cabecera) y la CHR en
; el 16 + PRG (sector PRG / 512): se busca el sector recorriendo los tramos de clústeres y se copia con `bloque` de
; lanzar.s, que salta los 16 primeros bytes (saltar = 16) y lleva la cuenta de lo que falta.

        .setcpu "6502"
        .include "os.inc"

        .export mjo_inicial, mjo_recargar
        .export mj_ok
        .import bloque, tramo_chr, prg_rest, chr_rest, saltar, banco_prg, banco_chr, l_prg16, l_chr8, r_ini, l_prg_hi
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
T_RUT     = $D500               ; zona de trabajo (TRAB; el menú la rehace al entrar en la carpeta): la rutina final,
T_STUB    = $D580               ; el trozo que va a la pila del juego,
T_DEST    = $D5A0               ; su sitio (S - ST_LEN, en la página $0100)
T_VEC     = $D5A2               ; y su dirección

        .segment "ESTADO"
mj_ok:      .res 1              ; 1 = lo de abajo es del último multijuego lanzado
mj_ini:     .res 4              ; primer clúster de la ROM
mj_prg16:   .res 2              ; PRG de la cabecera, en bancos de 16 KiB (hasta 4095)
mj_chr8:    .res 1              ; CHR, en bancos de 8 KiB (0 = CHR-RAM)
mj_mapper:  .res 1              ; reg 131 y reg 141 del juego (cabecera: mapper 7-0; byte 8 de NES 2.0)
mj_n20:     .res 1

        .segment "FDSBSS"
mj_salto:   .res 2              ; sectores del archivo que faltan por saltar hasta el primero que se copia
mj_n:       .res 3              ; sectores del tramo actual (24 bits: una ROM de 32 MiB seguida pasa de 65535)
mj_pedido:  .res 1
mj_ven:     .res 7              ; copia de $5FF9-$5FFF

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
        lda     mj_chr8                 ; CHR-RAM (el COOLBOY): nada que copiar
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

; ---------------------------------------------------------------------------------------------------- mj_recargar
mjo_recargar:
        lda     mj_ok
        beq     @mal
        ldx     #6                      ; la ventana de la FPGA ($5FF9-$5FFF) antes de tocar nada
@v:     lda     MJ_VEN+1,x
        sta     mj_ven,x
        dex
        bpl     @v
        lda     mj_ven                  ; el trozo pedido (bit 7: pedido desde la RAM)
        and     #$3F
        jsr     mj_trozo
        bcc     :+
@mal:   rts
:       ldx     #REG_MAPPER_HI          ; el submapper y el mapper alto (la vuelta los borra); el reg 131, al final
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
        lda     mj_n20                  ; el 228 (110.RBF): la escritura que eligió el banco; el 268 no la necesita (se
        and     #$0F                    ; queda la de $4017 de la plantilla)
        bne     :+
        lda     mj_ven+1
        sta     T_STUB + (st_dir - stub)
        lda     mj_ven+2
        sta     T_STUB + (st_dir - stub) + 1
        lda     mj_ven+3
        sta     T_STUB + (st_dato - stub)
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
        lda     e_s                     ; el trozo acaba en $0100 + S - 1 (el pha de dentro escribe en $0100 + S)
        sec
        sbc     #ST_LEN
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
