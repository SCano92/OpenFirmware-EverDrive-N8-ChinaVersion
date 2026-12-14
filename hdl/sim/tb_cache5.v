// tb_cache5.v — Caché de bancos del 112.RBF (n8_os_iface.v + mapper_mmc5 #(.CACHE(1))): MMC5 de hasta 1 MiB de PRG y
// 1 MiB de CHR con la SRAM de 512 KiB + 512 KiB. Ver docs/cache-bancos.md.
//   - el OS escribe la tabla (regs 145/146) y los bancos de la ROM se leen del hueco que dice;
//   - un registro de banco en uso con su página fuera da la parada en la siguiente lectura de la ROM ($6C $FC $FF) con
//     la página en $5FF9, el PPUCTRL del juego en $5FFA y por dónde seguía en $5FFD/$5FFE; no en los vectores;
//   - en el modo OS los registros del MMC5 no cambian; al volver, con la página cargada, se lee del hueco nuevo;
//   - los bits de uso ($5FE0-$5FEB) y su borrado (reg 147);
//   - un registro que no se usa con el modo de ahora no para; CHR en modo 1 KiB con $5130; RESET;
//   - con sprites de 8x8 se usa el último juego escrito (A o B); el PPUMASK del juego en $5FFB.
// Ejecutar: make -C hdl sim (se compila aparte, con -DN8_RBF_112).
`timescale 1ns/1ps

module tb_cache5;

`include "tb_bus.vh"

    task tabla(input [7:0] idx, input [7:0] val);
        begin os_reg(8'd145, idx); os_reg(8'd146, val); end
    endtask

    task ventana(input [2:0] i, input [7:0] want, input [8*64-1:0] msg);
        begin expect_read(16'h5FF8 + i, 8'hFF, want, msg); end
    endtask

    task parada(input [15:0] pc, input [8*64-1:0] msg);
        begin
            cpu_read(pc);
            check(last_cpu_d === 8'h6C, msg);
            cpu_read(pc + 1);
            check(last_cpu_d === 8'hFC, "parada: $FC");
            cpu_read(pc + 2);
            check(last_cpu_d === 8'hFF, "parada: $FF");
            check(dut.os_mode == 1, "parada: modo OS tras el JMP ($FFFC)");
        end
    endtask

    task arrancar;
        begin start_game(8'd5, 5'd31, 8'd63, 8'd0); end
    endtask

    initial begin
        $dumpfile("tb_cache5.vcd");
        $dumpvars(0, tb_cache5);
        repeat (4) cpu_read(16'h0000);

        // ---------------------------------------------------------------- la tabla, desde el modo OS
        tabla(8'd63, 8'h9F);                                // PRG página 63 -> hueco 31
        tabla(8'd0, 8'h80);                                 // PRG 0 -> 0
        tabla(8'd2, 8'h85);                                 // PRG 2 -> 5
        os_reg(8'd145, 8'd128);                             // CHR 0 y 1 -> huecos 0 y 1 (el índice avanza solo)
        os_reg(8'd146, 8'h80);
        os_reg(8'd146, 8'h81);
        tabla(8'd138, 8'h87);                               // CHR 10 -> 7

        arrancar;
        check(dut.os_mode == 0, "MMC5 en el 112: modo juego");
        expect_prg(16'hFFFC, 19'h7FFFC, "encendido: $5117 = $FF (página 63) -> hueco 31");
        check(last_cpu_d === 8'hzz, "encendido: sin parada");
        cpu_write(16'h2000, 8'hA8);                         // PPUCTRL del juego (8x16: también el juego B)
        cpu_write(16'h5100, 8'h01);                         // 2 x 16 KiB
        cpu_write(16'h5115, 8'h84);                         // banco 4 de 8 KiB = página 2 -> hueco 5
        expect_prg(16'h8010, 19'h14010, "16K: página 2 en el hueco 5");
        expect_prg(16'hA010, 19'h16010, "16K: segunda mitad de la página");
        check(dut.os_mode == 0 && last_cpu_d === 8'hzz, "16K: sin parada");

        // ---------------------------------------------------------------- falta de PRG
        cpu_write(16'h5115, 8'hA0);                         // banco 32 = página 16: no está
        parada(16'hE123, "PRG: el opcode siguiente es $6C");
        ventana(0, 8'h4D, "PRG: pendiente");
        ventana(1, 8'h10, "PRG: página 16");
        ventana(2, 8'hA8, "PRG: el PPUCTRL del juego");
        ventana(5, 8'h23, "PRG: sigue en $E123 (bajo)");
        ventana(6, 8'hE1, "PRG: sigue en $E123 (alto, bit 15)");
        expect_read(16'h5FE3, 8'hFF, 8'h80, "uso: el hueco 31 ($5117)");
        expect_read(16'h5FE0, 8'hFF, 8'h20, "uso: el hueco 5 (la página 2 estuvo en $8000)");
        expect_read(16'h5FE4, 8'hFF, 8'h01, "uso: el hueco 0 de la CHR");
        cpu_write(16'h5115, 8'h84);                         // el OS no cambia los registros del juego
        cpu_write(16'h2000, 8'h00);
        tabla(8'd16, 8'h89);                                // página 16 -> hueco 9
        os_reg(8'd147, 8'd0);                               // borrar los bits de uso
        repeat (2) cpu_read(16'h0000);
        expect_read(16'h5FE0, 8'hFF, 8'h00, "uso borrado: el hueco 5 ya no está en uso");
        expect_read(16'h5FE3, 8'hFF, 8'h80, "uso borrado: el hueco 31 sigue en uso");
        expect_read(16'h5FE1, 8'hFF, 8'h02, "uso borrado: el hueco 9 (la página 16) ya está");
        os_reg(8'd144, 8'd0);
        ventana(0, 8'h00, "reg 144: nada pendiente");
        arrancar;
        check(dut.os_mode == 0, "vuelta: modo juego");
        expect_prg(16'h8010, 19'h24010, "vuelta: $5115 sigue en la página 16 -> hueco 9");
        check(last_cpu_d === 8'hzz, "vuelta: sin parada");

        // ---------------------------------------------------------------- registros que no se usan y vectores
        cpu_write(16'h5114, 8'hC0);                         // página 32, pero en 16K no se usa
        expect_prg(16'hE000, 19'h7E000, "16K: $5114 no se usa: sin parada");
        cpu_write(16'h5116, 8'hC0);
        expect_prg(16'hE002, 19'h7E002, "16K: $5116 tampoco");
        cpu_write(16'h5100, 8'h02);                         // 16K + 8K + 8K: ahora $5116 sí
        expect_prg(16'hFFFA, 19'h7FFFA, "vector: sin parada aunque falte");
        check(last_cpu_d === 8'hzz, "vector: nadie conduce");
        parada(16'hE200, "modo 2: $5116 en uso para en el opcode");
        ventana(1, 8'h20, "modo 2: página 32");
        tabla(8'd32, 8'h8A);                                // página 32 -> hueco 10
        os_reg(8'd144, 8'd0);
        arrancar;
        expect_prg(16'hC010, 19'h28010, "modo 2: $5116 = banco 64 (página 32, mitad 0) -> hueco 10");
        cpu_write(16'h5116, 8'hC1);
        expect_prg(16'hC010, 19'h2A010, "modo 2: banco 65 -> segunda mitad del hueco 10");
        cpu_write(16'h5100, 8'h01);

        // ---------------------------------------------------------------- CHR: 1 KiB, $5130 y falta
        cpu_write(16'h5101, 8'h03);                         // 1 KiB
        cpu_write(16'h5120, 8'h52);                         // banco 82 de 1 KiB = página 10, tercer KiB
        cpu_read(16'h0000);                                 // (el valor físico llega ~120 ns después de la escritura)
        expect_chr(14'h0010, 19'h0E810, "CHR: página 10 en el hueco 7 (KiB 58)");
        expect_chr(14'h0410, 19'h00010, "CHR: $5121 = 0 en el hueco 0");
        check(dut.os_mode == 0, "CHR: sin parada");
        cpu_write(16'h5130, 8'h01);
        cpu_write(16'h5121, 8'h00);                         // banco 256 = página 32: no está
        parada(16'hE300, "CHR: el opcode siguiente es $6C");
        ventana(1, 8'hA0, "CHR: página 32 (bit 7)");
        tabla(8'd160, 8'h8C);                               // CHR 32 -> hueco 12
        os_reg(8'd144, 8'd0);
        arrancar;
        expect_chr(14'h0410, 19'h18010, "CHR: $5121 = página 32 -> hueco 12 (KiB 96)");
        expect_chr(14'h0010, 19'h0E810, "CHR: $5120 no ha cambiado");
        check(dut.os_mode == 0, "CHR: sin parada tras cargarla");

        // ---------------------------------------------------------------- 8x8: el último juego escrito (A o B); PPUMASK
        cpu_write(16'h2000, 8'h88);                         // sprites de 8x8
        cpu_write(16'h2001, 8'h1E);                         // PPUMASK del juego
        cpu_write(16'h5130, 8'h01);
        cpu_write(16'h5128, 8'h40);                         // juego B: banco 320 = página 40, que no está; en 8x8, B se usa
        parada(16'hE400, "8x8: el último escrito es B: parada");
        ventana(1, 8'hA8, "8x8: página 40 (bit 7)");
        ventana(2, 8'h88, "8x8: PPUCTRL del juego en $5FFA");
        ventana(3, 8'h1E, "PPUMASK del juego en $5FFB");
        tabla(8'd168, 8'h8D);                               // CHR 40 -> hueco 13
        os_reg(8'd144, 8'd0);
        arrancar;
        cpu_read(16'h0000);
        expect_chr(14'h0010, 19'h1A010, "8x8: con B el último, todo con B (página 40 -> hueco 13)");
        check(dut.os_mode == 0, "8x8: sin parada tras cargarla");
        cpu_write(16'h5130, 8'h00);
        cpu_write(16'h5120, 8'h52);                         // vuelve a A
        cpu_read(16'h0000);
        expect_chr(14'h0010, 19'h0E810, "8x8: con A el último, todo con A");

        // ---------------------------------------------------------------- sacar una página de la tabla
        os_reg(8'd145, 8'd0);                               // (en el juego no se escribe)
        back_to_menu;
        ventana(0, 8'h00, "RESET: nada pendiente");
        tabla(8'd63, 8'h00);                                // el OS saca la página 63
        tabla(8'd62, 8'h9F);
        arrancar;
        parada(16'hFFF0, "RESET: $5117 = $FF ya no está: parada");
        ventana(1, 8'h3F, "RESET: página 63");
        tabla(8'd63, 8'h9E);
        os_reg(8'd144, 8'd0);
        arrancar;
        expect_prg(16'hFFFC, 19'h7BFFC, "RESET: página 63 en el hueco 30");

        if (errors == 0) $display("tb_cache5: TODO BIEN");
        else             $display("tb_cache5: %0d FALLOS", errors);
        $finish;
    end
endmodule
