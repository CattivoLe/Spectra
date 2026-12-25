#!/usr/bin/env python3
"""Spectra Wi-Fi sensor: thin key-fob enclosure for the Waveshare ESP32-C5-MINI-KIT.

No battery, no pin headers. Two printed parts: a tray (floor, walls, key-ring
horns either side of the USB-C port) and a full-length lid that snaps into it
and covers the horns too, so the key ring passes through both. The top
carries the Spectra mark: rings rippling out from the RGB LED, the way the app
icon's rings spread from its glowing dot.

Board numbers come from Waveshare's dimension drawing
(docs.waveshare.com/ESP32-C5-MINI-KIT). Heights of parts are not published:
the case takes any PCB from PCB_T_MIN to PCB_T_MAX; USB_H and MODULE_H are
estimates, measure them and rebuild if the fit is off.

Coordinates: x across the board (0..21), y along it from the USB edge (0)
toward the antenna (28.5 at the PCB end, 34.25 at the antenna tip), z up from
the bottom of the fob. All sizes in mm.

    python3 -m venv .venv && .venv/bin/pip install manifold3d numpy matplotlib
    .venv/bin/python keyfob.py            # writes stl/ and viewer-data/
"""

import math
import os
import sys

import numpy as np
from manifold3d import CrossSection, JoinType, Manifold

# --- board (Waveshare drawing) -------------------------------------------------
PCB_W, PCB_L = 21.0, 28.50
ANT_W, ANT_OVER = 15.40, 5.75          # module antenna hangs past the PCB end
USB_W, USB_OVER = 8.95, 1.25           # USB-C body width, overhang past PCB edge
USB_LEN = 7.35                         # receptacle depth (typical 16-pin USB-C)
PIN_X = (PCB_W - 17.78) / 2            # pad column, 2.54 pitch
BOOT_XY = (3.25, 1.9)
RESET_XY = (17.65, 1.9)
RGB_XY = (16.6, 6.3)
# USB shield legs poke out under the PCB: two pairs, read off the underside photo
USB_LEG_X = (6.1, 14.9)
USB_LEG_Y = ((0.1, 2.3), (4.1, 6.9))

# --- estimates: measure your board ---------------------------------------------
PCB_T_MIN, PCB_T_MAX = 1.0, 1.6   # PCB thickness is not published: room for either
USB_H = 3.26     # USB-C receptacle height above the PCB (top-mount)
MODULE_H = 2.45  # ESP32-C5-MINI-1 height above the PCB
LEG_DEPTH = 0.8  # how far USB shield legs stick out under the PCB

# --- enclosure -------------------------------------------------------------------
FLOOR = 1.2      # under the PCB
LID_T = 1.2      # lid plate
WALL = 1.5
CLR = 0.2        # board to wall
FINGER_GAP = 0.2 # lid fingers to PCB top
TOP_GAP = 0.25   # USB-C top to lid underside
FIT = 0.12       # lid skirt to tray wall, each side
SKIRT_T, SKIRT_H = 0.9, 1.8
NUB = 0.3        # snap bump height on the skirt
HORN_LEN = 6.5   # key-ring horns past the USB face
NOTCH_W = 12.8   # gap between horns, for the USB-C plug overmold
RING_HOLE = 3.4  # key-ring hole
PIN_HOLE = 1.3   # paper-clip access to BOOT and RESET
LED_HOLE = 1.6   # light out of the RGB LED (fill with a drop of clear resin, or leave open)
END_R = 5.5      # corner radius at the antenna end
HORN_R = 3.0
EDGE_CH = 0.6    # stepped chamfer on the outer top and bottom edges
GROOVE_W, GROOVE_D, RING_STEP = 0.7, 0.45, 2.6
TEXT = "SPECTRA"

# --- derived ---------------------------------------------------------------------
Z_PCB = FLOOR
Z_PCB_TOP = Z_PCB + PCB_T_MAX
Z_LID = Z_PCB_TOP + USB_H + TOP_GAP     # lid underside, tray top
H = Z_LID + LID_T                       # overall thickness
ANT_X0 = (PCB_W - ANT_W) / 2
ANT_TIP = PCB_L + ANT_OVER
USB_X0 = (PCB_W - USB_W) / 2
USB_FACE = -USB_OVER
X0, X1 = -CLR - WALL, PCB_W + CLR + WALL
Y_FACE = USB_FACE - 0.05                # tray outer face around the port, flush with the receptacle
Y_END = ANT_TIP + CLR + WALL
Y_HORN = Y_FACE - HORN_LEN
CX = PCB_W / 2

SEG = 96


def rect(x0, y0, x1, y1):
    return CrossSection.square((x1 - x0, y1 - y0)).translate((x0, y0))


def circle(x, y, d, seg=SEG):
    return CrossSection.circle(d / 2, seg).translate((x, y))


def rounded(cs, r):
    """Round convex corners by r."""
    return cs.offset(-r, JoinType.Round, quality=SEG).offset(r, JoinType.Round, quality=SEG)


def filleted(cs, r):
    """Round concave corners by r."""
    return cs.offset(r, JoinType.Round, quality=SEG).offset(-r, JoinType.Round, quality=SEG)


def prism(cs, z0, z1):
    return Manifold.extrude(cs, z1 - z0).translate((0, 0, z0))


def chamfered(cs, z0, z1, bottom=0.0, top=0.0, steps=4):
    """Extrude with stepped edge chamfers (prints the same as a true chamfer at 0.15 mm layers)."""
    parts = []
    zb, zt = z0 + bottom, z1 - top
    parts.append(prism(cs, zb, zt))
    for i in range(steps):
        if bottom > 0:
            a = z0 + bottom * i / steps
            b = z0 + bottom * (i + 1) / steps
            parts.append(prism(cs.offset(-bottom * (steps - i) / steps, JoinType.Round, quality=SEG), a, b))
        if top > 0:
            a = zt + top * i / steps
            b = zt + top * (i + 1) / steps
            parts.append(prism(cs.offset(-top * (i + 1) / steps, JoinType.Round, quality=SEG), a, b))
    return union(parts)


def union(items):
    from manifold3d import OpType
    return Manifold.batch_boolean(list(items), OpType.Add)


def cs_union(items):
    from manifold3d import OpType
    return CrossSection.batch_boolean(list(items), OpType.Add)


# --- outlines --------------------------------------------------------------------
def body_outline():
    main = rect(X0, Y_FACE, X1, Y_END)
    # round only the antenna-end corners: build a rounded copy and take its far half
    far = rounded(main, END_R) ^ rect(X0, CX, X1, Y_END)
    near = rect(X0, Y_FACE, X1, CX + 0.01)
    horns = rounded(rect(X0, Y_HORN, X1, Y_FACE + HORN_R * 2), HORN_R)
    notch = rect(CX - NOTCH_W / 2, Y_HORN - 1, CX + NOTCH_W / 2, Y_FACE)
    shape = cs_union([far, near, horns]) - notch
    return filleted(shape, 0.8)


def cavity_outline():
    pcb = rect(0, 0, PCB_W, PCB_L)
    ant = rect(ANT_X0, PCB_L - 1, ANT_X0 + ANT_W, ANT_TIP)
    return cs_union([pcb, ant]).offset(CLR, JoinType.Miter)


def ring_holes(d):
    y = (Y_HORN + Y_FACE) / 2
    return [circle(x, y, d) for x in ((X0 + CX - NOTCH_W / 2) / 2, (X1 + CX + NOTCH_W / 2) / 2)]


def ring_pattern():
    """Grooves rippling out from the RGB LED, kept off the outer edge."""
    field = body_outline().offset(-1.4, JoinType.Round, quality=SEG)
    rings = []
    r = 2.4
    while r < 60:
        rings.append(circle(*RGB_XY, 2 * r + GROOVE_W) - circle(*RGB_XY, 2 * r - GROOVE_W))
        r += RING_STEP
    return (cs_union(rings) ^ field) - cs_union(ring_holes(RING_HOLE + 1.6))


def text_outline(s, height):
    from matplotlib.font_manager import FontProperties
    from matplotlib.textpath import TextPath

    tp = TextPath((0, 0), s, size=height, prop=FontProperties(family="DejaVu Sans", weight="bold"))
    polys = [p for p in tp.to_polygons() if len(p) >= 3]
    cs = CrossSection.even_odd(polys)
    (bx0, by0, bx1, by1) = cs.bounds()
    return cs.translate((-(bx0 + bx1) / 2, -(by0 + by1) / 2))


# --- parts -----------------------------------------------------------------------
SKIRT_X = (-CLR + FIT, -CLR + FIT + SKIRT_T)          # left skirt, mirrored on the right
SKIRT_Y = (1.0, 26.0)
SNAP_Y = (6.0, 20.0)                                  # each snap 5 mm long, starting here
FINGER_Y = (3.0, 23.5)
Z_SNAP = Z_LID - SKIRT_H / 2


def tray():
    t = chamfered(body_outline(), 0, Z_LID, bottom=EDGE_CH)

    cut = [prism(cavity_outline(), FLOOR, Z_LID + 1)]
    # USB-C: slot through the end wall, open to the top (the lid closes it)
    cut.append(prism(rect(USB_X0 - 0.25, Y_FACE - 1, USB_X0 + USB_W + 0.25, 0.5), Z_PCB + PCB_T_MIN - 0.1, Z_LID + 1))
    # floor relief for the USB shield legs: one strip per side, open to the board edge
    for x in USB_LEG_X:
        strip = rect(x - 1.2, -CLR, x + 1.2, USB_LEG_Y[1][1] + 1.0)
        cut.append(prism(strip, FLOOR - LEG_DEPTH, FLOOR + 0.1))
    cut += [prism(h, -1, H + 1) for h in ring_holes(RING_HOLE)]
    # snap grooves in the inner long walls
    for y in SNAP_Y:
        for gx0 in (-CLR - NUB - 0.15, PCB_W + CLR - 0.05):
            g = prism(rect(gx0, y - 0.5, gx0 + NUB + 0.2, y + 5.5), Z_SNAP - 0.45, Z_SNAP + 0.45)
            cut.append(g)
    # fingernail notch at the antenna end, to open the lid
    cut.append(prism(rect(CX - 3, Y_END - 0.9, CX + 3, Y_END + 1), Z_LID - 0.8, Z_LID + 1))
    # name on the bottom, mirrored so it reads right with the fob turned over
    name = text_outline(TEXT, 4.2).rotate(90).mirror((1, 0)).translate((CX, 21.5))
    cut.append(prism(name, -1, 0.5))
    return t - union(cut)


def lid(pcb_t=PCB_T_MAX):
    """The fingers reach down to a PCB of thickness pcb_t; the rest does not depend on it."""
    outline = body_outline()
    plate = chamfered(outline, Z_LID, H, top=EDGE_CH)
    add = [plate]
    for sx in (1, -1):
        def mx(x0, x1):
            return (x0, x1) if sx > 0 else (PCB_W - x1, PCB_W - x0)

        a, b = mx(*SKIRT_X)
        add.append(prism(rect(a, SKIRT_Y[0], b, SKIRT_Y[1]), Z_LID - SKIRT_H, Z_LID + 0.01))
        # snap bumps on the outer face of the skirt
        for y in SNAP_Y:
            s = SKIRT_X[0]
            for w, z0, z1 in ((NUB, Z_SNAP - 0.2, Z_SNAP + 0.3), (NUB / 2, Z_SNAP - 0.42, Z_SNAP - 0.19)):
                # full bump, then a half-height step below it so the lid slides in
                if sx > 0:
                    bump = rect(s - w, y, s + 0.01, y + 5)
                else:
                    bump = rect(PCB_W - s - 0.01, y, PCB_W - s + w, y + 5)
                add.append(prism(bump, z0, z1))
        # fingers that hold the PCB down along its edge (over the pads, no parts there)
        for y in FINGER_Y:
            add.append(prism(rect(a, y, b, y + 2.0), Z_PCB + pcb_t + FINGER_GAP, Z_LID - SKIRT_H + 0.01))
    # antenna-end skirt, clear of the antenna itself (it sits lower)
    add.append(prism(rect(ANT_X0 + 1.5, ANT_TIP + CLR - FIT - SKIRT_T, ANT_X0 + ANT_W - 1.5, ANT_TIP + CLR - FIT),
                     Z_LID - SKIRT_H, Z_LID + 0.01))
    part = union(add)

    cut = [prism(ring_pattern(), H - GROOVE_D, H + 1)]
    cut += [prism(h, Z_LID - 1, H + 1) for h in ring_holes(RING_HOLE)]
    for (x, y) in (BOOT_XY, RESET_XY):
        cut.append(prism(circle(x, y, PIN_HOLE), Z_LID - 1, H + 1))
        cut.append(Manifold.extrude(circle(0, 0, PIN_HOLE), 0.5, scale_top=(2.0, 2.0)).translate((x, y, H - 0.5)))
    cut.append(prism(circle(*RGB_XY, LED_HOLE), Z_LID - 1, H + 1))
    cut.append(Manifold.extrude(circle(0, 0, 3.2), 0.6, scale_top=(0.5, 0.5)).translate((*RGB_XY, Z_LID - 0.01)))
    return part - union(cut)


# --- board dummy, for interference checks ----------------------------------------
def board(pcb_t=PCB_T_MAX):
    top = Z_PCB + pcb_t
    p = [prism(rect(0, 0, PCB_W, PCB_L), Z_PCB, top)]
    p.append(prism(rect(USB_X0, USB_FACE, USB_X0 + USB_W, USB_FACE + USB_LEN), top, top + USB_H))
    mod_y0 = ANT_TIP - 20.5
    p.append(prism(rect(ANT_X0 + 0.5, mod_y0, ANT_X0 + ANT_W - 0.5, PCB_L), top, top + MODULE_H))
    p.append(prism(rect(ANT_X0, PCB_L - 0.5, ANT_X0 + ANT_W, ANT_TIP), top, top + 0.8))
    for (x, y) in (BOOT_XY, RESET_XY):
        p.append(prism(rect(x - 1.0, y - 0.8, x + 1.0, y + 0.8), top, top + 1.5))
    for x in USB_LEG_X:
        for y0, y1 in USB_LEG_Y:
            p.append(prism(rect(x - 0.5, y0, x + 0.5, y1), Z_PCB - LEG_DEPTH + 0.1, Z_PCB))
    return union(p)


# --- output ----------------------------------------------------------------------
def write_stl(m, path):
    mesh = m.to_mesh()
    v = np.asarray(mesh.vert_properties)[:, :3]
    f = np.asarray(mesh.tri_verts)
    tri = v[f]
    n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-12
    data = np.zeros(len(f), dtype=[("n", "<f4", 3), ("v", "<f4", (3, 3)), ("a", "<u2")])
    data["n"], data["v"] = n, tri
    with open(path, "wb") as fh:
        fh.write(b"Spectra keyfob".ljust(80, b" "))
        fh.write(np.uint32(len(f)).tobytes())
        fh.write(data.tobytes())


def write_json(m, path):
    """Indexed mesh for viewer.html (the artifact host does not serve .stl)."""
    import json
    mesh = m.to_mesh()
    v = np.round(np.asarray(mesh.vert_properties)[:, :3], 3)
    f = np.asarray(mesh.tri_verts)
    with open(path, "w") as fh:
        json.dump({"v": v.ravel().tolist(), "f": f.ravel().tolist()}, fh, separators=(",", ":"))


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    out = os.path.join(here, "stl")
    os.makedirs(out, exist_ok=True)

    t, l, b = tray(), lid(), board()
    l_thin = lid(PCB_T_MIN)
    for name, m in (("tray", t), ("lid", l), ("lid-pcb-1.0", l_thin)):
        if m.status().name != "NoError" or m.genus() < 0:
            sys.exit(f"{name}: bad mesh {m.status()}")

    # print orientation: tray as is, lid upside down (flat top on the bed)
    write_stl(t, os.path.join(out, "tray.stl"))
    write_stl(l.rotate((180, 0, 0)).translate((0, 0, H)), os.path.join(out, "lid.stl"))
    write_stl(l_thin.rotate((180, 0, 0)).translate((0, 0, H)), os.path.join(out, "lid-pcb-1.0.stl"))
    write_stl(t + l, os.path.join(out, "assembled.stl"))
    write_stl(b, os.path.join(out, "board-dummy.stl"))
    view = os.path.join(here, "viewer-data")
    os.makedirs(view, exist_ok=True)
    for name, m in (("tray", t), ("lid", l.rotate((180, 0, 0)).translate((0, 0, H))), ("board", b)):
        write_json(m, os.path.join(view, name + ".json"))

    for name, part, pcb_t in (("lid", l, PCB_T_MAX), ("lid", l, PCB_T_MIN), ("lid-pcb-1.0", l_thin, PCB_T_MIN)):
        bd = board(pcb_t)
        clash = [(t ^ bd).volume(), (part ^ bd).volume(), (t ^ part).volume()]
        print(f"{name}, PCB {pcb_t}: clash tray-board, lid-board, tray-lid = " + ", ".join(f"{abs(c):.3f}" for c in clash))
        if max(clash) > 0.001:
            sys.exit("parts collide")
    (x0, y0, z0, x1, y1, z1) = (t + l).bounding_box()
    print(f"size {x1 - x0:.1f} x {y1 - y0:.1f} x {z1 - z0:.2f} mm")
    print(f"lid gap over USB-C {Z_LID - Z_PCB_TOP - USB_H:.2f}, over module {Z_LID - Z_PCB_TOP - MODULE_H:.2f}")
    print(f"volumes: tray {t.volume() / 1000:.2f} cm3, lid {l.volume() / 1000:.2f} cm3")
    return t, l, b


if __name__ == "__main__":
    main()
