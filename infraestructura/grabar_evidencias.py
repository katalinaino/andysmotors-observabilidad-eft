#!/usr/bin/env python3
"""
grabar_evidencias.py - graba los tres dashboards de Grafana mientras corre la
simulacion, para armar los GIF de evidencias dinamicas.

Cada N segundos pide a Grafana (Image Renderer) una imagen de cada dashboard con
el rango [inicio de la simulacion, ahora]: es exactamente lo que veria alguien
con el dashboard abierto y refresco automatico. Cada cuadro se guarda con la
hora real en el nombre, para cruzarlo con la bitacora del simulador.

    python3 grabar_evidencias.py --desde "2026-12-11 01:06:00" --cada 30 --salida ~/evidencias/cuadros
    python3 grabar_evidencias.py --armar ~/evidencias/cuadros     # arma los GIF al final
"""
import argparse, base64, glob, os, time, urllib.request
from datetime import datetime

DASH = {"infraestructura": "andys-infra", "negocio": "andys-negocio", "costos_finops": "andys-costos"}
TITULOS = {"infraestructura": "1 · Infraestructura (SRE)", "negocio": "2 · Salud del negocio",
           "costos_finops": "3 · Costos y Pérdidas"}

def render(uid, desde_ms, hasta_ms, clave, ancho=1800, alto=1150):
    url = (f"http://localhost:3000/render/d/{uid}?orgId=1&kiosk&width={ancho}&height={alto}"
           f"&from={desde_ms}&to={hasta_ms}&tz=America/Santiago&timeout=40")
    req = urllib.request.Request(url)
    req.add_header("Authorization", "Basic " + base64.b64encode(f"admin:{clave}".encode()).decode())
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()

def grabar(args):
    clave = open(os.path.expanduser("~/grafana_admin.txt")).read().strip()
    desde = int(datetime.strptime(args.desde, "%Y-%m-%d %H:%M:%S").timestamp() * 1000)
    os.makedirs(args.salida, exist_ok=True)
    fin = time.time() + args.minutos * 60
    while time.time() < fin:
        t0 = time.time()
        ahora = datetime.now().strftime("%H%M%S")
        for nombre, uid in DASH.items():
            try:
                png = render(uid, desde, int(time.time() * 1000), clave)
                open(os.path.join(args.salida, f"{nombre}_{ahora}.png"), "wb").write(png)
            except Exception as e:
                print(ahora, nombre, "error:", e, flush=True)
        print(ahora, "cuadros listos", flush=True)
        time.sleep(max(1, args.cada - (time.time() - t0)))

def armar(carpeta, ancho=1280):
    from PIL import Image, ImageDraw, ImageFont
    try:
        fb = ImageFont.truetype("/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf", 22)
    except Exception:
        fb = ImageFont.load_default()
    for nombre in DASH:
        archivos = sorted(glob.glob(os.path.join(carpeta, f"{nombre}_*.png")))
        if not archivos:
            continue
        cuadros = []
        for a in archivos:
            hora = os.path.basename(a).split("_")[-1][:6]
            im = Image.open(a).convert("RGB")
            im = im.resize((ancho, int(im.height * ancho / im.width)), Image.LANCZOS)
            lienzo = Image.new("RGB", (ancho, im.height + 38), (17, 18, 23))
            lienzo.paste(im, (0, 38))
            d = ImageDraw.Draw(lienzo)
            d.text((12, 7), f"Andys Motors · {TITULOS[nombre]} · INC-2026-1114 simulado · {hora[:2]}:{hora[2:4]}:{hora[4:]}",
                   font=fb, fill=(235, 235, 235))
            cuadros.append(lienzo.quantize(colors=192, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE))
        dur = [350] * len(cuadros); dur[-1] = 3000
        salida = os.path.join(carpeta, "..", f"{nombre}.gif")
        cuadros[0].save(salida, save_all=True, append_images=cuadros[1:], duration=dur, loop=0)
        print(salida, len(cuadros), "cuadros")

if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--desde"); p.add_argument("--cada", type=int, default=30)
    p.add_argument("--minutos", type=int, default=66); p.add_argument("--salida", default=os.path.expanduser("~/evidencias/cuadros"))
    p.add_argument("--armar")
    a = p.parse_args()
    armar(a.armar) if a.armar else grabar(a)
