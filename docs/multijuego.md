# Multijuego: ROMs de más de 512 KiB de PRG (Action 52)

La SRAM PRG del N8 clon mide 512 KiB (la FPGA solo maneja A10-A18). Action 52 (mapper 228) trae 1,5 MiB de PRG en tres
chips de 512 KiB y 512 KiB de CHR. El 110.RBF y el OS la juegan **por trozos**: en la SRAM PRG está un trozo (un chip);
cuando el juego lee de otro, la FPGA devuelve el control al OS, que carga ese trozo desde la SD y sigue el juego donde
iba. La CHR (512 KiB) cabe entera y se carga una vez.

## Cómo va

1. **Abrir la ROM.** `leer_cabecera` acepta PRG de más de 512 KiB solo con el mapper 228 (8 bits, sin «trainer»):
   `l_grande` = 1. `lanzar` usa el **110.RBF** (no está en MAPROUT: el 228 normal sigue en el 101) y, en lugar de la
   copia normal, `mj_inicial` (overlay, `os/src/mj_ovl.s`) guarda en ESTADO el primer clúster y los tamaños, copia la CHR
   y el trozo 0, y escribe el **reg 144** = 0. El reg 132 queda en 31 (512 KiB).
2. **En el juego.** El mapper da en `prg_hi` el trozo de cada lectura de `$8000-$FFFF` (228: el chip, con el 3 = 2).
   Si no es el del reg 144, esa lectura y las dos siguientes las contesta la FPGA con `JMP ($FFFC)` (`$6C $FC $FF`),
   como la vuelta suave de la prueba F0, y se pasa al modo OS con lo pendiente anotado: el trozo pedido, la última
   escritura en `$8000-$FFFF` (la que eligió el banco) y la dirección de esa lectura (por donde seguía el juego).
3. **En el OS.** `principal` mira `$5FF8` antes de nada (sin subir la fuente a la CHR, que pisaría la del juego). Con
   `$4D` monta la tarjeta y llama a `mj_recargar`: lee `$5FF9-$5FFF`, copia el trozo, escribe el reg 144 (borra lo
   pendiente) y, desde la RAM, reg 131 = 228, repite la escritura y salta a la dirección guardada. Si algo falla, sigue
   el menú del OS como en cualquier vuelta.
4. **RESET** en el juego vuelve al menú del OS (no queda nada pendiente).

Ventana de la FPGA (modo OS, solo el 110.RBF): `$5FF8` = `$4D` si hay trozo pendiente; `$5FF9` = trozo pedido;
`$5FFA/B` = dirección de la última escritura (bit 15 = 1); `$5FFC` = su dato; `$5FFD/E` = dirección por la que seguía
el juego; `$5FFF` = trozo cargado.

## Límites

- La RAM de la CPU se pierde en cada cambio de trozo (el OS la usa para leer la tarjeta). Action 52 no la necesita:
  cada juego empieza desde cero.
- Se cuenta con que la lectura de otro trozo es la del opcode que sigue al cambio de banco. Si una NMI o IRQ cae justo
  ahí, la secuencia no es esa (muy poco probable; las de Action 52 no coinciden en el simulador).
- Un trozo tarda lo que 512 KiB de la tarjeta (unos 3 s). Al encender Action 52 hay tres cambios (chip 1, el 0 de la
  presentación y otra vez el 1) además de la carga inicial de la CHR y del chip 0.

## Otros multijuegos

Para otro mapper: su módulo da `prg_hi` (bits de la PRG por encima de 512 KiB), se instancia en el bloque
`N8_RBF_110` de `n8_top.v` con `N8_MAPPER_MJ`, se añade a `mj_on` y al case del selector, y `leer_cabecera` lo acepta.
Vale para los multijuegos en los que el cambio de trozo va seguido de un salto (lo normal al elegir un juego).

## Pruebas

- `hdl/sim/tb_multijuego.v` (`make -C hdl sim`).
- `tools/multijuego/simular_mj.py --rom ACTION52.nes --trabajo DIR`: el OS de verdad (sin la BIOS), la SD con FAT32 y un
  modelo del 110.RBF; abre la ROM desde el menú, sigue el arranque de Action 52 y lanza un juego de cada chip.
- Prueba F0 (vuelta suave sin RESET): `tools/multijuego/f0/LEEME.md`.
