#!/usr/bin/env python3
"""bancos_a_sc5.py MEDICION.bancos.gz SALIDA.sc5 [--buscar] — Perfil inicial de la caché del 117.RBF (MMC5 grande) a partir
de una medición de bancos de EmuDrive (Herramientas → Medir los bancos de una ROM grande). GPL-3.0-or-later.

La medición: una línea JSON (rom, mapper, prg, chr, fotogramas) y luego una línea por tramo de fotogramas iguales:
«n PRG CHR1 CHR2», n = fotogramas, PRG = 128 bits en hexadecimal (bancos de 8 KiB usados; byte i, bit j = banco 8i + j),
CHR1 y CHR2 = 1024 bits cada uno (bancos de 1 KiB).

El perfil es el mismo sector que escribe el OS (mj_ovl.s: c5_perfil_grabar): +0 "N8C5", +4 prg16, +5 chr8, +16 la página
de cada hueco (0-63 PRG; 64-127 CHR con el bit 7; $FF = ninguna), el resto a cero. La última página de PRG va siempre en el
hueco 63 (los vectores no paran). Los otros 63 huecos de PRG: las páginas de la medición en el orden en que el juego las usa
por primera vez (con --buscar, además, cambios de una en una mientras bajen las cargas). La CHR: las páginas usadas y, en
los huecos que sobran, las demás desde la 0.

Las cargas se cuentan con un modelo del reloj de c5_meter (mj_ovl.s): la manecilla avanza y se salta los huecos con el bit
de uso; los bits de uso se borran en cada carga. Es una cuenta por fotogramas (no por instrucciones): sirve para comparar
perfiles, no para predecir las paradas exactas en la consola.

Se copia a la SD como EDFC/CACHE/<nombre de la ROM sin la extensión>.sc5 (el mismo nombre que la ROM en la tarjeta).
"""
import argparse
import gzip
import json
import pathlib
import sys

p = argparse.ArgumentParser()
p.add_argument('medicion')
p.add_argument('salida')
p.add_argument('--buscar', action='store_true', help='mejorar el orden de primer uso con cambios de una página')
a = p.parse_args()

datos = pathlib.Path(a.medicion).read_bytes()
if datos[:2] == b'\x1f\x8b':
    datos = gzip.decompress(datos)
lineas = datos.decode().split('\n')
cab = json.loads(lineas[0])
if cab.get('mapper') != 5:
    sys.exit(f'la medición es del mapper {cab.get("mapper")}: el perfil es para el MMC5 (117.RBF)')
PRG16 = cab['prg'] // 16384
CHR8 = cab['chr'] // 8192
PRG8 = PRG16 * 2
if PRG16 <= 32 and CHR8 <= 64:
    sys.exit('la ROM cabe entera en la SRAM: no necesita perfil')
ULTIMA = PRG8 - 1


def bits(h, desp=0):
    s = set()
    for i, x in enumerate(bytes.fromhex(h)):
        for j in range(8):
            if x >> j & 1:
                s.add((i * 8 + j) >> desp)
    return s


tramos = []
for l in lineas[1:]:
    if l.strip():
        n, pr, c1, c2 = l.split()
        tramos.append((int(n), bits(pr), bits(c1, 3) | bits(c2, 3)))


def cargas(inicial, cual, fijo=None):
    """Cargas con el reloj, empezando con `inicial` (64 huecos). cual = 1 PRG, 2 CHR."""
    huecos = list(inicial)
    mano, uso, n = 0, set(), 0
    for _, *usadas in tramos:
        for pg in sorted(usadas[cual - 1]):
            if pg in huecos:
                uso.add(huecos.index(pg))
                continue
            for _ in range(128):
                h, mano = mano, (mano + 1) & 63
                if h != fijo and h not in uso:
                    break
            huecos[h] = pg
            uso = {h}
            n += 1
    return n


orden = []
for _, pr, _ in tramos:
    for pg in sorted(pr):
        if pg not in orden and pg != ULTIMA:
            orden.append(pg)
prg = orden[:63] + [None] * (63 - len(orden[:63]))
if a.buscar:
    mejor = cargas(prg + [ULTIMA], 1, 63)
    otra = True
    while otra:
        otra = False
        for i in range(63):
            for pg in orden:
                if pg in prg:
                    continue
                t = prg[:]
                t[i] = pg
                c = cargas(t + [ULTIMA], 1, 63)
                if c < mejor:
                    mejor, prg, otra = c, t, True
prg = prg + [ULTIMA]
chr_usadas = []
for _, _, ch in tramos:
    for pg in sorted(ch):
        if pg not in chr_usadas:
            chr_usadas.append(pg)
chr_ = (chr_usadas + [pg for pg in range(CHR8) if pg not in chr_usadas])[:64]

sin = list(range(63)) + [ULTIMA]
print(f'{cab.get("rom")}: {sum(t[0] for t in tramos)} fotogramas, {len(set().union(*[t[1] for t in tramos]))} páginas de '
      f'PRG y {len(chr_usadas)} de CHR usadas')
print(f'cargas de PRG (modelo del reloj): sin perfil {cargas(sin, 1, 63)}, con este perfil {cargas(prg, 1, 63)}')
print(f'cargas de CHR (modelo del reloj): sin perfil {cargas(list(range(64)), 2)}, con este perfil {cargas(chr_, 2)}')

s = bytearray(512)
s[0:4] = b'N8C5'
s[4] = PRG16
s[5] = CHR8
for i, pg in enumerate(prg):
    s[16 + i] = 0xFF if pg is None else pg
for i, pg in enumerate(chr_):
    s[80 + i] = 0x80 | pg
pathlib.Path(a.salida).write_bytes(bytes(s))
print(f'{a.salida}: 512 bytes')
