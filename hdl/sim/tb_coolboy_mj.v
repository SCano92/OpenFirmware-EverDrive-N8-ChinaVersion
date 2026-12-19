// tb_coolboy_mj.v — Multijuego del 111.RBF (n8_os_iface.v + mapper_coolboy #(.MJ(1))): COOLBOY (NES 2.0 268) de hasta
// 32 MiB por trozos de 512 KiB, con trozos de 6 bits y la petición desde la RAM ($5FF1-$5FF3).
//   - con los registros de encendido el juego empieza en el trozo 0 (el menú) y se lee de la SRAM PRG;
//   - el lanzador (en la RAM) escribe X0/X1 de otro trozo, la dirección de vuelta en $5FF2/$5FF3 y pide en $5FF1:
//     modo OS en esa misma escritura, ventana con el bit 7 de $5FF9 y la dirección tal cual;
//   - en el modo OS los registros del mapper no cambian (escrituras en $6000 y $8000 del OS); al volver al juego
//     con el trozo cargado se lee el banco que tenía;
//   - el salto al juego en otro trozo es una falta normal (opcode): $6C $FC $FF y la ventana sin el bit 7;
//   - RESET borra los registros y lo pendiente; con otro mapper en el 111 no hay petición;
//   - submapper 1 (MINDKIDS, los multijuegos de armar de clusterrr.com): los registros exteriores en $5000-$5FEF, no en
//     $6000; escribirlos lleva el juego a otro trozo (falta).
// Ejecutar: make -C hdl sim (se compila aparte, con -DN8_RBF_111).
`timescale 1ns/1ps

module tb_coolboy_mj;

`include "tb_bus.vh"

    task arrancar(input [5:0] trozo);
        begin
            os_reg(8'd144, {2'd0, trozo});
            start_game12(12'd268, 4'd0, 5'd31, 8'd0, 8'd0);   // 512 KiB de PRG (un trozo), CHR-RAM
        end
    endtask

    task ventana(input [2:0] i, input [7:0] want, input [8*64-1:0] msg);
        begin
            expect_read(16'h5FF8 + i, 8'hFF, want, msg);
        end
    endtask

    task falta(input [15:0] pc, input [8*64-1:0] msg);
        begin
            cpu_read(pc);
            check(last_cpu_d === 8'h6C, msg);
            cpu_read(pc + 1);
            check(last_cpu_d === 8'hFC, "falta: $FC");
            cpu_read(pc + 2);
            check(last_cpu_d === 8'hFF, "falta: $FF");
            check(dut.os_mode == 1, "falta: modo OS tras el JMP ($FFFC)");
        end
    endtask

    initial begin
        $dumpfile("tb_coolboy_mj.vcd");
        $dumpvars(0, tb_coolboy_mj);
        repeat (4) cpu_read(16'h0000);
        ventana(0, 8'h00, "al encender no hay nada pendiente");

        // ---------------------------------------------------------------- el menú, en el trozo 0
        arrancar(6'd0);
        check(dut.os_mode == 0, "268 en el 111: modo juego");
        expect_prg(16'hFFFC, 19'h7FFFC, "trozo 0: vector de la SRAM PRG (banco $3F)");
        check(last_cpu_d === 8'hzz, "trozo 0: nadie conduce");
        cpu_write(16'h8000, 8'h06);                         // R6 = 5 (ventana $8000)
        cpu_write(16'h8001, 8'h05);
        expect_prg(16'h8123, 19'h0A123, "trozo 0: R6 = 5 en $8000");
        check(dut.os_mode == 0 && last_cpu_d === 8'hzz, "trozo 0: sin falta");

        // ---------------------------------------------------------------- el lanzador pide el trozo 36 desde la RAM
        cpu_write(16'h6000, 8'h20);                         // X0: base bits 7-6 = 10
        cpu_write(16'h6001, 8'h04);                         // X1: base bits 5-4 = 01 -> base $90 = trozo 36
        check(dut.os_mode == 0, "escribir X0/X1 desde la RAM no vuelve al OS");
        cpu_write(16'h5FF2, 8'h80);                         // vuelta a $0280
        cpu_write(16'h5FF3, 8'h02);
        check(dut.os_mode == 0, "$5FF2/$5FF3 no vuelven al OS");
        cpu_write(16'h5FF1, 8'h00);
        check(dut.os_mode == 1, "$5FF1: modo OS en la misma escritura");
        cpu_read(16'hFFFC);
        check(last_ram_ce && last_prg_addr == 19'h1FFFC && last_cpu_d === 8'hzz, "$5FF1: el JMP ($FFFC) lee el vector del OS");
        ventana(0, 8'h4D, "petición: pendiente 'M'");
        ventana(1, 8'hA4, "petición: bit 7 + trozo 36");
        ventana(5, 8'h80, "petición: vuelta $0280 (bajo)");
        ventana(6, 8'h02, "petición: vuelta $0280 (alto, bit 15 = 0)");
        ventana(7, 8'h00, "petición: trozo cargado 0");

        // ---------------------------------------------------------------- el OS no toca los registros del mapper
        cpu_write(16'h6000, 8'h00);
        cpu_write(16'h6001, 8'h00);
        cpu_write(16'h8000, 8'h06);
        cpu_write(16'h8001, 8'h00);
        os_reg(8'd144, 8'd36);
        ventana(0, 8'h00, "reg 144: nada pendiente");
        ventana(7, 8'h24, "trozo cargado: 36");
        start_game12(12'd268, 4'd0, 5'd31, 8'd0, 8'd0);     // reg 141 y reg 131 otra vez
        check(dut.os_mode == 0, "trozo 36: modo juego");
        expect_prg(16'h8123, 19'h0A123, "trozo 36: el banco de antes (R6 = 5), sin falta");
        check(dut.os_mode == 0 && last_cpu_d === 8'hzz, "trozo 36: nadie conduce");

        // ---------------------------------------------------------------- el salto al juego, en el trozo 40
        cpu_write(16'h6001, 8'h14);                         // X1: base bit 3 = 1
        cpu_write(16'h6000, 8'h22);                         // X0: base bits 2-0 = 2 (bits enmascarados)
        cpu_write(16'h6001, 8'h08);                         // X1 = $08: base bits 5-4 = 10 -> base $A2 = trozo 40
        cpu_write(16'h8000, 8'h06);
        cpu_write(16'h8001, 8'h03);                         // R6 = 3: banco $A03 (la base pone los bits 11-6)
        falta(16'h8000, "trozo 40: el opcode del juego es $6C");
        ventana(0, 8'h4D, "trozo 40: pendiente");
        ventana(1, 8'h28, "trozo 40: trozo 40 sin bit 7");
        ventana(5, 8'h00, "trozo 40: sigue en $8000 (bajo)");
        ventana(6, 8'h80, "trozo 40: sigue en $8000 (alto, bit 15 = 1)");
        os_reg(8'd144, 8'd40);
        start_game12(12'd268, 4'd0, 5'd31, 8'd0, 8'd0);
        expect_prg(16'h8000, 19'h06000, "trozo 40: banco $A03 -> $06000 de la SRAM");
        check(dut.os_mode == 0 && last_cpu_d === 8'hzz, "trozo 40: en el juego");

        // ---------------------------------------------------------------- el registro de los últimos 64 ciclos
        cpu_read(16'h8123);
        cpu_write(16'h6002, 8'h00);
        cpu_write(16'h5FF2, 8'h34);
        cpu_write(16'h5FF3, 8'h06);
        cpu_write(16'h5FF1, 8'h00);                         // petición: el registro se queda quieto
        check(dut.os_mode == 1, "registro: modo OS");
        cpu_write(16'h5FE0, 8'h00);                         // índice a 0
        begin : lee_reg
            integer k;
            reg [15:0] ad [0:63];
            reg        es [0:63];
            for (k = 0; k < 64; k = k + 1) begin
                cpu_read(16'h5FE0); ad[k][7:0]  = last_cpu_d;
                cpu_read(16'h5FE1); ad[k][15:8] = last_cpu_d;
                cpu_read(16'h5FE2); es[k]       = last_cpu_d[0];
            end
            check(ad[63] == 16'h5FF1 && es[63], "registro: el último ciclo, la escritura en $5FF1");
            check(ad[62] == 16'h5FF3 && es[62] && ad[61] == 16'h5FF2 && es[61], "registro: $5FF2/$5FF3");
            check(ad[60] == 16'h6002 && es[60], "registro: la escritura en $6002");
            check(ad[59] == 16'h8123 && !es[59], "registro: la lectura de $8123 (A15)");
        end
        cpu_write(16'h5FE0, 8'h00);
        cpu_read(16'h5FE0);
        cpu_read(16'h5FE1);
        cpu_read(16'h5FE2);
        os_reg(8'd144, 8'd40);                              // vuelta al juego (el 40 ya está)
        start_game12(12'd268, 4'd0, 5'd31, 8'd0, 8'd0);

        // ---------------------------------------------------------------- RESET: registros a cero, nada pendiente
        cpu_write(16'h5FF1, 8'h00);                         // una petición...
        check(dut.os_mode == 1, "petición antes del RESET");
        back_to_menu;                                       // ...y RESET
        ventana(0, 8'h00, "RESET: nada pendiente");
        check(dut.os.mj_pet == 1'b0, "RESET: sin bit 7");
        arrancar(6'd0);
        expect_prg(16'hFFFC, 19'h7FFFC, "RESET: los registros vuelven a cero (trozo 0)");
        check(dut.os_mode == 0 && last_cpu_d === 8'hzz, "RESET: sin falta");
        back_to_menu;

        // ---------------------------------------------------------------- submapper 1: registros en $5000
        os_reg(8'd144, 8'd0);
        start_game12(12'd268, 4'd1, 5'd31, 8'd0, 8'd0);
        cpu_write(16'h8000, 8'h06);
        cpu_write(16'h8001, 8'h03);
        cpu_write(16'h6000, 8'h20);                         // en el submapper 1, $6000 no es X0...
        cpu_write(16'h6001, 8'h04);
        expect_prg(16'h8000, 19'h06000, "sub 1: $6000/$6001 no cambian de trozo");
        check(dut.os_mode == 0 && last_cpu_d === 8'hzz, "sub 1: sin falta por $6000");
        cpu_write(16'h5000, 8'h20);                         // ...$5000/$5001 sí: base $90 = trozo 36
        cpu_write(16'h5001, 8'h04);
        falta(16'h8000, "sub 1: X0/X1 en $5000/$5001 llevan al trozo 36");
        ventana(1, 8'h24, "sub 1: trozo 36");
        back_to_menu;

        // ---------------------------------------------------------------- otro mapper en el 111: sin petición
        start_game(8'd0, 5'd1, 8'd0, 8'd0);
        cpu_write(16'h5FF1, 8'h00);
        check(dut.os_mode == 0, "NROM: $5FF1 no hace nada");
        expect_prg(16'h8016, 19'h00016, "NROM: sin vuelta");
        check(last_cpu_d === 8'hzz, "NROM: nadie conduce");
        back_to_menu;

        if (errors == 0) $display("tb_coolboy_mj: TODO BIEN");
        else             $display("tb_coolboy_mj: %0d FALLOS", errors);
        $finish;
    end
endmodule
