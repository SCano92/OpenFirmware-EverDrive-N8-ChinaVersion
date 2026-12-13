# 112.RBF: MMC5 con caché de bancos

Para ROM MMC5 (mapper 5) de más de 512 KiB de PRG o de CHR, hasta 1 MiB + 1 MiB (p. ej. el hack
*Zelda: Legend of Link*). La SRAM del N8 tiene 512 KiB de PRG y 512 KiB de CHR: hace de caché de
páginas de la ROM, que el OS carga desde la SD cuando el juego pide una que no está.

## Cómo va

- Páginas: PRG de 16 KiB (32 huecos en la SRAM PRG), CHR de 8 KiB (64 huecos en la SRAM CHR).
- Tabla en una M4K de 256 × 8: índices 0-63 = páginas PRG, 128-255 = páginas CHR; bit 7 = cargada,
  bits bajos = hueco.
- Cada registro de banco del MMC5 ($5114-$5117, $5120-$512B) lleva su valor físico, traducido por la
  tabla (búsqueda prioritaria del registro recién escrito, ~120 ns, más un barrido continuo de los 16).
- Un registro *en uso* (según los modos PRG/CHR y el sprite 8×16) cuya página no está levanta
  `c_miss`; la siguiente lectura de ROM (salvo los vectores $FFFA-$FFFF) hace la vuelta al OS como el
  110/111: `JMP ($FFFC)`, se guarda la RAM en el banco 9 y el OS carga la página.
- Ventana del OS: $5FF9 = página pedida (bit 7 = CHR), $5FFA = último PPUCTRL del juego, $5FFB = último PPUMASK,
  $5FFD/$5FFE = PC, $5FE0-$5FEB = bits de uso (4 bytes PRG, 8 CHR).
- Registros del OS: 145 = índice de la tabla, 146 = valor (escribe y avanza), 147 = borra los bits de uso.
- En modo OS los registros del MMC5 quedan congelados.
- Con sprites de 8x8, como el MMC5 real, se usa el último juego de registros CHR escrito (A o B), y la caché mira
  ese juego (Super Street Fighter 3 cambia el B a mitad de pantalla). El 103.RBF sigue usando siempre A.

## El OS (os/src/mj_ovl.s)

- Carga inicial: los primeros 512 KiB de CHR (huecos 0-63) y las páginas PRG 0-30 más la última (63)
  en el hueco 31. Una ROM que cabe entera se refleja con máscara.
- Página que falta: víctima por reloj sobre los bits de uso, se saca de la tabla, se carga la nueva,
  se actualiza la tabla, se borran los bits de uso y el juego sigue con su RAM, sus registros y su
  PPUCTRL (el stub, ST_LEN + 4 bytes por debajo de S; espera al comienzo del VBlank para que una carga dentro de la NMI no reciba otra NMI encima).

## Límites

- Cada carga es una pausa de ~0,5 s con la pantalla en negro; al volver, el OS repone el PPUCTRL y el PPUMASK del juego.
- No hay PRG modo 0 (32 KiB), ExRAM modo 1 ni split de CHR por la caché.

## 113.RBF: mapper 63 (Powerful 250-in-1)

- `mapper_bmc63.v`: el latch de dirección del 63 (Mesen2 Bmc63) con la misma tabla, solo PRG: 256 páginas de 16 KiB
  (hasta 4 MiB) en 32 huecos de la SRAM PRG; la CHR es 8 KiB de RAM. El OS (`c63_inicial`) carga al abrir las páginas
  0-31; una página más allá de la ROM es la de `página mod prg16` (192 páginas en el 250-in-1).
- **Lanzador en la RAM.** El menú copia sus gráficos y salta a los juegos desde la RAM ($0300, $0740): elige el banco y
  lee la ROM con lecturas de datos, en las que la parada no puede caer. Si a la escritura de banco que deja la falta le
  sigue un opcode en la RAM, `n8_os_iface.v` apunta esa dirección y la página (`c_rm`) y para después:
  - en el primer opcode de la ROM tras una escritura que no es de la pila, o
  - en una lectura de una ventana sin su página (su dato es basura de todos modos). Esa lectura puede ser un dato: el
    $FC y el $FF solo se sirven si los dos ciclos siguientes son las lecturas del JMP ($FFFC) (dirección + 1, + 2); si
    no, se anula y la CPU sigue (`c_esp`, `c_abort`).

  `$5FFD/$5FFE` = la dirección de la RAM (bit 15 = 0); el OS carga la página y vuelve allí, y el lanzador repite lo que
  hizo, ya con la página buena (un instante de basura en pantalla). El PPUCTRL y el PPUMASK que se reponen son los de
  antes de la falta. Vale para código de la RAM que se puede repetir desde ese punto (los lanzadores de los
  multijuegos); una NMI entre medias perdería su vuelta.

## Pruebas

- `make sim` (hdl): `tb_cache5` (tabla, fallos PRG/CHR, vectores, registros sin uso, bits de uso, RESET).
- EmuDrive (rama claude/project-thread-439z4v): el OS real con el modelo del 112; Zelda arranca y la
  posición de Link cada 1000 cuadros coincide con la ejecución directa.
- `tools/multijuego/simular_mj.py` y `simular_cb.py` (110/111): 0 fallos con el OS nuevo.
- `tb_cache63` (113): bancos del 63, falta, bus abierto, bits de uso, RESET y el lanzador en la RAM (datos que no
  paran, parada tras una escritura y JMP ($FFFC) a una página que falta). EmuDrive: el menú del 250-in-1 y siete juegos
  lanzados desde él con el OS real.
