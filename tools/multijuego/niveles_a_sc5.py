#!/usr/bin/env python3
"""niveles_a_sc5.py — Perfil «por niveles» de la caché del 117.RBF (MMC5 grande), OpenFirmware 1.3.0.60. GPL-3.0-or-later.

  niveles_a_sc5.py BASE.sc5 SALIDA.sc5 --clave 0xCC --nivel 3=cloud.bancos.gz --nivel 8=shade.bancos.gz ... [--modelo]

El OS (cb_ovl.s: c5_nivel), en cada página que falta, lee una variable de la RAM del juego (--clave: el nivel; Mega Man
7: $00CC) y carga en esa parada todas las páginas del grupo «valor + 1»: una parada larga al entrar en el nivel, como la
carga de un CD, en vez de muchas cortas dentro de él. Además aprende: una página que falta sin grupo pasa al del nivel, y
una de otro nivel pasa a fija; el perfil se graba en la SD en cada parada, así que la vez siguiente ya entra en la carga.

El perfil (un sector, como el de c5_perfil_grabar): +0 "N8C5", +4 prg16, +5 chr8, +8 'N', +9/+10 la dirección de la
clave, +16 la página de cada hueco (de BASE.sc5: el contenido inicial de la caché), +144 un byte por página (0-127 PRG,
128-255 CHR): bits 6-0 = grupo (nivel + 1), bit 7 = fija (el reloj no la saca).

Grupos a partir de mediciones de EmuDrive (Herramientas → Medir los bancos), una o más por nivel (--nivel N=archivo):
  - las páginas que solo usa un nivel: su grupo;
  - las que usan dos o más niveles (el motor, el jugador, el marcador, los menús): fijas, las más usadas primero, hasta
    --fijas-prg / --fijas-chr (antes, las fijas de BASE); las que no caben quedan sin grupo (se cargan de una en una, como antes);
  - las fijas y las de un nivel no pasan de 40 por lado (CN_TOPE en cb_ovl.s): se quedan las más usadas.

--modelo cuenta las paradas con un modelo del reloj de c5_meter (por fotogramas, no por instrucciones: para comparar),
con el perfil BASE y con el nuevo, en cada medición como si fuera una sesión aparte (empezando con la caché de BASE).
"""
import argparse
import gzip
import json
import pathlib
import sys
from collections import Counter

CN_TOPE = 40         # cb_ovl.s: fijas + las de un nivel, por lado (el reloj necesita huecos libres)


def leer(f):
    d = pathlib.Path(f).read_bytes()
    if d[:2] == b'\x1f\x8b':
        d = gzip.decompress(d)
    ls = d.decode().split('\n')
    cab = json.loads(ls[0])
    fr = []
    for l in ls[1:]:
        if not l.strip():
            continue
        p = l.split()
        n, P, C = int(p[0]), bytes.fromhex(p[1]), bytes.fromhex(p[2])
        ps = frozenset(i for i in range(len(P) * 8) if P[i >> 3] >> (i & 7) & 1)
        cs = frozenset(128 + (i >> 3) for i in range(len(C) * 8) if C[i >> 3] >> (i & 7) & 1)
        fr.append((n, ps | cs))
    return cab, fr


class Cache:
    """Modelo de c5_falta / c5_meter / c5_grupo / c5_nivel (mj_ovl.s, cb_ovl.s)."""

    def __init__(self, perfil, clave=None):
        self.g = bytearray(perfil[144:400])
        pag = perfil[16:144]
        self.huecos = [[pag[i] if pag[i] != 0xFF else None for i in range(64)],
                       [(pag[64 + i] if pag[64 + i] != 0xFF else None) for i in range(64)]]
        self.huecos[1] = [None if x is None else x for x in self.huecos[1]]   # CHR: página con el bit 7 (128-255)
        self.mano = [0, 0]
        self.ref = [set(), set()]
        self.clave = clave
        self.paradas = 0
        self.cargadas = 0

    def esta(self, p):
        return p in self.huecos[p >> 7]

    def usar(self, ps):
        for p in ps:
            y = p >> 7
            if p in self.huecos[y]:
                self.ref[y].add(self.huecos[y].index(p))

    def meter(self, p, cg, ref, pedida=True):
        y = p >> 7
        if p in self.huecos[y]:
            return
        h = None
        for _ in range(128):
            c = self.mano[y]
            self.mano[y] = (c + 1) & 63
            v = self.huecos[y][c]
            if c in ref[y]:
                continue
            if v is not None and (self.g[v] & 0x80 or self.g[v] == cg):
                continue
            h = c
            break
        if h is None:
            if not pedida:                       # 1.3.0.61: las de un grupo no sacan una que se usa
                return
            h = c
        ref[y].add(h)
        self.huecos[y][h] = p
        self.cargadas += 1

    def falta(self, p, nivel):
        self.paradas += 1
        ref = [set(self.ref[0]), set(self.ref[1])]
        cg = self.g[p] & 0x7F or 0xFF
        if self.clave is not None and nivel is not None and nivel < 0x7E:
            cg = nivel + 1
            b = self.g[p]
            tope = lambda m: sum(1 for i in m if self.g[i] & 0x80 or self.g[i] & 0x7F == cg)
            if tope(range(128)) > CN_TOPE or tope(range(128, 256)) > CN_TOPE:
                cg = self.g[p] & 0x7F or 0xFF
            elif tope(range(0, 128) if p < 128 else range(128, 256)) < CN_TOPE and not b & 0x80:
                if b & 0x7F == 0:
                    self.g[p] = cg
                elif b & 0x7F != cg:
                    self.g[p] |= 0x80
        self.meter(p, cg, ref)
        if cg != 0xFF:
            for i in range(256):
                if self.g[i] & 0x7F == cg:
                    self.meter(i, cg, ref, False)
        self.ref = [set(), set()]

    def sesion(self, frames, nivel):
        for n, ps in frames:
            for p in sorted(ps):
                if not self.esta(p):
                    self.falta(p, nivel)
            self.usar(ps)


def main():
    a = argparse.ArgumentParser()
    a.add_argument('base')
    a.add_argument('salida')
    a.add_argument('--clave', default='0xCC', help='dirección de la variable del nivel en la RAM del juego')
    a.add_argument('--nivel', action='append', default=[], help='N=medición.bancos.gz (valor de la clave en ese nivel)')
    a.add_argument('--fijas-prg', type=int, default=16, help='fijas de PRG como mucho (las fijas de BASE primero)')
    a.add_argument('--fijas-chr', type=int, default=16)
    a.add_argument('--modelo', action='store_true')
    o = a.parse_args()
    base = bytearray(pathlib.Path(o.base).read_bytes()[:512])
    if base[:4] != b'N8C5':
        sys.exit(f'{o.base}: no es un perfil del 117 (N8C5)')
    clave = int(o.clave, 0)
    med = {}
    for x in o.nivel:
        n, f = x.split('=', 1)
        med.setdefault(int(n, 0), []).append(leer(f))
    for n, l in med.items():
        for cab, _ in l:
            if cab.get('prg') != base[4] * 16384 or cab.get('chr') != base[5] * 8192:
                sys.exit(f'una medición del nivel {n} es de otra ROM')
    uso = Counter()                                  # fotogramas de cada página
    por_nivel = {}
    for n, l in med.items():
        s = set()
        for _, fr in l:
            for k, ps in fr:
                s |= ps
                for p in ps:
                    uso[p] += k
        por_nivel[n] = s
    cuenta = Counter(p for s in por_nivel.values() for p in s)
    g = bytearray(256)
    for lado, lim in ((range(0, 128), o.fijas_prg), (range(128, 256), o.fijas_chr)):
        fijas = [p for p in lado if base[144 + p] & 0x80]          # las de BASE (p. ej. las que se leen desde la WRAM)
        comp = sorted((p for p in lado if cuenta[p] >= 2 and p not in fijas), key=lambda p: -uso[p])
        for p in (fijas + comp)[:max(lim, len(fijas))]:
            g[p] = 0x80
        nf = sum(1 for p in lado if g[p] & 0x80)
        for n, s in por_nivel.items():
            unicas = sorted((p for p in s if p in lado and cuenta[p] == 1), key=lambda p: -uso[p])
            for p in unicas[:CN_TOPE - nf]:
                g[p] = n + 1
    nuevo = bytearray(base)
    nuevo[8] = ord('N')
    nuevo[9] = clave & 0xFF
    nuevo[10] = clave >> 8
    nuevo[144:400] = g
    pathlib.Path(o.salida).write_bytes(bytes(nuevo))
    for lado, nom in ((range(0, 128), 'PRG'), (range(128, 256), 'CHR')):
        gr = Counter(g[p] & 0x7F for p in lado if g[p] & 0x7F)
        print(f'{nom}: {sum(1 for p in lado if g[p] & 0x80)} fijas; por nivel: ' +
              ', '.join(f'{n - 1}: {k}' for n, k in sorted(gr.items())))
    if o.modelo:
        print('paradas (páginas cargadas)      perfil base      por niveles   por niveles, 2.ª vez')
        aprend = bytearray(nuevo)
        for n, l in sorted(med.items()):
            for i, (_, fr) in enumerate(l):
                c0 = Cache(base)
                c0.sesion(fr, None)
                c1 = Cache(nuevo, clave)
                c1.sesion(fr, n)
                aprend[144:400] = c1.g
                c2 = Cache(aprend, clave)
                c2.sesion(fr, n)
                print(f'  nivel {n:3d} ({i + 1}): {c0.paradas:12d} ({c0.cargadas:3d}) {c1.paradas:12d} ({c1.cargadas:3d}) '
                      f'{c2.paradas:12d} ({c2.cargadas:3d})')
        # una partida seguida: todas las mediciones una detrás de otra (la caché pasa de un nivel al siguiente), dos veces
        print('seguidas (la caché pasa de un nivel a otro), por nivel: paradas / páginas cargadas')
        orden = [(n, fr) for n, l in sorted(med.items(), key=lambda x: -x[0]) for _, fr in l]
        for nom, perfil, cl in (('perfil base', base, None), ('por niveles', nuevo, clave)):
            c = Cache(perfil, cl)
            filas = []
            for vuelta in range(2):
                for n, fr in orden:
                    p0, k0 = c.paradas, c.cargadas
                    c.sesion(fr, n if cl is not None else None)
                    filas.append(f'{n}:{c.paradas - p0}/{c.cargadas - k0}')
            print(f'  {nom:12s} total {c.paradas:4d} paradas, {c.cargadas:4d} páginas   ' + ' '.join(filas))


if __name__ == '__main__':
    main()
