; mj_ovl.s — multijuego: ROMs de más de 512 KiB de PRG (Action 52, mapper 228) con el 110.RBF, por trozos de 512 KiB.
; GPL-3.0-or-later, código propio. Ver docs/multijuego.md y hdl/rtl/n8_os_iface.v («multijuego»).
;
; Va en la ranura del overlay 1 (OPCOVL, tras las opciones): entradas 1 (mj_inicial) y 2 (mj_recargar) de su tabla.
;
; mj_inicial (desde lanzar, con el 110.RBF ya configurado): guarda en ESTADO lo que hace falta para volver a leer la
; ROM (su primer clúster y los tamaños), copia la CHR entera y el trozo 0 de la PRG, escribe el reg 144 = 0 y deja
; l_prg16 = 32 (el reg 132 tapa 512 KiB). Acarreo = 1 y A = L_SD si falla.
;
; mj_recargar (desde principal, al volver de un juego con un trozo pendiente; la tarjeta y la FAT ya montadas): lee
; la ventana $5FF8-$5FFF de la FPGA, copia el trozo pedido a la SRAM PRG, escribe el reg 144 y vuelve al juego: reg 131 =
; 228, la escritura que eligió el banco otra vez y salto a donde seguía. Solo vuelve si algo falla (y entonces el OS
; enseña su menú como en cualquier vuelta).
;
; El trozo k empieza en el byte 16 + k x 512 KiB del archivo (sector k x 1024, tras los 16 de la cabecera) y la CHR en
; el 16 + PRG (sector PRG / 512): se busca el sector recorriendo los tramos de clústeres y se copia con `bloque` de
; lanzar.s, que salta los 16 primeros bytes (saltar = 16) y lleva la cuenta de lo que falta.

        .setcpu "6502"
        .include "os.inc"

        .export mjo_inicial, mjo_recargar
        .export mj_ok
        .import bloque, tramo_chr, prg_rest, chr_rest, saltar, banco_prg, banco_chr, l_prg16, l_chr8, r_ini
        .importzp lz_dst, lz_bloques
        .import tramo_ini, tramo_sig, tr_lba, tr_n, tr_fin, fat_desp, arch_ini
        .import sd_multi_ini, sd_parar, sd_base, en_juego
        .importzp sd_lba

REG_PRG   = 128
REG_TROZO = 144                 ; FPGA (110.RBF): trozo de 512 KiB cargado; borra lo pendiente
VENTANA   = $4800
MJ_VEN    = $5FF8               ; FPGA (110.RBF), modo OS: lo pendiente (n8_os_iface.v)
MJ_MAPPER = 228
STUB      = $0200               ; el salto al juego corre en la RAM (RAMCOD: las rutinas de lanzar ya no hacen falta)

        .segment "ESTADO"
mj_ok:      .res 1              ; 1 = lo de abajo es del último multijuego lanzado
mj_ini:     .res 4              ; primer clúster de la ROM
mj_prg16:   .res 1              ; PRG de la cabecera, en bancos de 16 KiB
mj_chr8:    .res 1              ; CHR, en bancos de 8 KiB

        .segment "FDSBSS"
mj_salto:   .res 2              ; sectores del archivo que faltan por saltar hasta el primero que se copia
mj_n:       .res 2              ; sectores del tramo actual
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
        lda     l_chr8
        sta     mj_chr8
        lda     #1
        sta     mj_ok
        ; la CHR: sector PRG / 512 = prg16 x 32
        lda     #0
        sta     mj_salto+1
        lda     mj_prg16
        ldx     #5
@x32:   asl
        rol     mj_salto+1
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
        lda     #0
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
        lda     mj_pedido               ; bancos de 16 KiB que quedan desde este trozo (32 como mucho)
        asl
        asl
        asl
        asl
        asl
        sta     mj_n                    ; (trozo x 32)
        lda     mj_prg16
        sec
        sbc     mj_n
        bcc     @mal
        beq     @mal
        cmp     #33
        bcc     :+
        lda     #32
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
        ldx     fat_desp
        beq     @lba
@x:     asl     mj_n
        rol     mj_n+1
        dex
        bne     @x
@lba:   lda     mj_salto                ; ¿el primer sector que se copia está en este tramo?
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
        sec
        lda     mj_n
        sbc     mj_salto
        sta     lz_bloques
        lda     mj_n+1
        sbc     mj_salto+1
        sta     lz_bloques+1
        lda     #0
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
        lda     mj_ven                  ; el trozo pedido
        jsr     mj_trozo
        bcs     @mal
        ldx     #(stub_fin - stub - 1)
@s:     lda     stub,x
        sta     STUB,x
        dex
        bpl     @s
        lda     mj_ven+1                ; la escritura: dirección y dato
        sta     STUB + (st_dir - stub)
        lda     mj_ven+2
        sta     STUB + (st_dir - stub) + 1
        lda     mj_ven+3
        sta     STUB + (st_dato - stub)
        lda     mj_ven+4                ; por donde seguía el juego
        sta     STUB + (st_pc - stub)
        lda     mj_ven+5
        sta     STUB + (st_pc - stub) + 1
        lda     #1
        sta     en_juego                ; un RESET en el juego vuelve al menú como siempre
        lda     #REG_MAPPER_MJ
        sta     REG_SEL
        jmp     STUB
@mal:   rts

REG_MAPPER_MJ = 131

; Se copia a STUB ($0200) y se completa: reg 131 = 228 (desde aquí $8000-$FFFF es el juego), la escritura, y el salto.
stub:   lda     #MJ_MAPPER
        sta     REG_DAT
        lda     #$FF
        sta     $4017                   ; APU: sin IRQ de la secuencia
st_dato = * + 1
        lda     #0
st_dir = * + 1
        sta     $8000
        ldx     #$FD
        txs
        lda     #0
        tax
        tay
st_pc = * + 1
        jmp     $8000
stub_fin:
