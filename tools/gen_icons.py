"""生成 XMedia Downloader 全套应用图标（Android / Windows / iOS）。

设计：对角渐变蓝底（#38C6FF → #1D9BF0 → #0B4FC0）+ 白色下载箭头与托盘，
      左上柔光、图形轻微投影，寓意「把 X 的图片/视频下载到本地」。
运行：python tools/gen_icons.py
"""

from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
S = 2048  # 超采样画布，最终 LANCZOS 下采样到各目标尺寸

C_TOP = (56, 198, 255)
C_MID = (29, 155, 240)
C_BOTTOM = (11, 79, 192)


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def gradient(size: int) -> Image.Image:
    n = 64
    small = Image.new("RGB", (n, n))
    px = small.load()
    for y in range(n):
        for x in range(n):
            t = (x + y) / (2 * (n - 1))
            if t < 0.55:
                px[x, y] = lerp(C_TOP, C_MID, t / 0.55)
            else:
                px[x, y] = lerp(C_MID, C_BOTTOM, (t - 0.55) / 0.45)
    return small.resize((size, size), Image.Resampling.BICUBIC)


def radial_glow(size: int) -> Image.Image:
    """左上角柔光，增加渐变层次。"""
    n = 96
    cx, cy, r = 0.16 * (n - 1), 0.06 * (n - 1), 0.95 * (n - 1)
    small = Image.new("L", (n, n), 0)
    px = small.load()
    for y in range(n):
        for x in range(n):
            d = ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5
            a = max(0.0, 1.0 - d / r)
            px[x, y] = int(255 * (a ** 2) * 0.24)
    alpha = small.resize((size, size), Image.Resampling.BICUBIC)
    layer = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    layer.putalpha(alpha)
    return layer


def glyph_mask(size: int) -> Image.Image:
    """白色下载图形（箭头 + 托盘）的 alpha 蒙版，坐标基于 1024 设计稿等比缩放。"""
    k = size / 1024
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)

    # 箭头杆（圆角矩形）
    shaft_w, shaft_top, shaft_bottom = 150 * k, 205 * k, 470 * k
    d.rounded_rectangle(
        [512 * k - shaft_w / 2, shaft_top, 512 * k + shaft_w / 2, shaft_bottom],
        radius=shaft_w / 2,
        fill=255,
    )
    # 箭头头（等腰三角形，与杆重叠衔接）
    d.polygon(
        [(512 * k, 690 * k), (305 * k, 425 * k), (719 * k, 425 * k)],
        fill=255,
    )
    # 托盘横条（圆角）
    d.rounded_rectangle(
        [255 * k, 745 * k, 769 * k, 825 * k],
        radius=40 * k,
        fill=255,
    )

    # 形态学开运算：把箭头尖端、三角两角、托盘角圆润化
    r = int(15 * k) | 1
    mask = mask.filter(ImageFilter.MinFilter(r))
    mask = mask.filter(ImageFilter.MaxFilter(r))
    return mask


def compose(size: int, rounded: bool) -> tuple[Image.Image, Image.Image | None]:
    """返回 (RGB 图像, alpha 蒙版或 None)。尺寸与超采样一致。"""
    k = size / 1024
    bg = gradient(size).convert("RGBA")
    bg.alpha_composite(radial_glow(size))

    glyph = glyph_mask(size)

    # 白色图形 + 轻微投影
    shadow = Image.new("RGBA", (size, size), (4, 30, 66, 255))
    shadow.putalpha(glyph.filter(ImageFilter.GaussianBlur(16 * k)).point(lambda v: int(v * 0.30)))
    bg.alpha_composite(shadow, (0, int(14 * k)))

    white = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    white.putalpha(glyph)
    bg.alpha_composite(white)

    alpha: Image.Image | None = None
    if rounded:
        radius = int(205 * k)
        alpha = Image.new("L", (size, size), 0)
        ImageDraw.Draw(alpha).rounded_rectangle([0, 0, size - 1, size - 1], radius=radius, fill=255)

    return bg.convert("RGB"), alpha


def render(size: int, rounded: bool, opaque: bool = False) -> Image.Image:
    rgb, alpha = compose(S, rounded)
    rgb = rgb.resize((size, size), Image.Resampling.LANCZOS)
    if alpha is None or opaque:
        return rgb
    a = alpha.resize((size, size), Image.Resampling.LANCZOS)
    out = rgb.convert("RGBA")
    out.putalpha(a)
    return out


def render_foreground(size: int) -> Image.Image:
    """Android 自适应图标前景：透明底 + 白色图形，图形长边占画布约 60%（安全区 61%）。"""
    glyph = glyph_mask(S)
    bbox = glyph.getbbox()
    crop = glyph.crop(bbox)
    target = int(size * 0.60)
    scale = target / max(crop.size)
    new_size = (max(1, round(crop.size[0] * scale)), max(1, round(crop.size[1] * scale)))
    small = crop.resize(new_size, Image.Resampling.LANCZOS)
    canvas = Image.new("L", (size, size), 0)
    canvas.paste(small, ((size - new_size[0]) // 2, (size - new_size[1]) // 2))
    out = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    out.putalpha(canvas)
    return out


def write(path: Path, img: Image.Image) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, optimize=True)
    print(f"  {path.relative_to(ROOT)}  {img.size[0]}x{img.size[1]}")


ANDROID_RES = ROOT / "android" / "app" / "src" / "main" / "res"


def build_android() -> None:
    legacy = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for d, px in legacy.items():
        write(ANDROID_RES / f"mipmap-{d}" / "ic_launcher.png", render(px, rounded=True))

    fg = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
    for d, px in fg.items():
        write(ANDROID_RES / f"mipmap-{d}" / "ic_launcher_foreground.png", render_foreground(px))

    anydpi = ANDROID_RES / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@drawable/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '</adaptive-icon>\n',
        encoding="utf-8",
    )
    drawable = ANDROID_RES / "drawable" / "ic_launcher_background.xml"
    drawable.parent.mkdir(parents=True, exist_ok=True)
    drawable.write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">\n'
        '    <gradient\n'
        '        android:angle="315"\n'
        '        android:startColor="#38C6FF"\n'
        '        android:centerColor="#1D9BF0"\n'
        '        android:endColor="#0B4FC0"\n'
        '        android:type="linear" />\n'
        '</shape>\n',
        encoding="utf-8",
    )
    print("  android adaptive-icon xml written")


def build_windows() -> None:
    ico = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    ico.parent.mkdir(parents=True, exist_ok=True)
    img = render(256, rounded=True)
    img.save(
        ico,
        format="ICO",
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )
    print(f"  {ico.relative_to(ROOT)}  multi-size ico")


def build_ios() -> None:
    appicon = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    contents = json.loads((appicon / "Contents.json").read_text(encoding="utf-8"))
    full = render(1024, rounded=False, opaque=True)
    for entry in contents.get("images", []):
        filename = entry.get("filename")
        if not filename:
            continue
        size = float(entry["size"].split("x")[0])
        scale = int(entry.get("scale", "1x").rstrip("x"))
        px = round(size * scale)
        src = full if px == 1024 else full.resize((px, px), Image.Resampling.LANCZOS)
        # iOS 图标必须为不透明 RGB
        src.convert("RGB").save(appicon / filename, optimize=True)
    print(f"  {appicon.relative_to(ROOT)}  {len(contents.get('images', []))} files")


def main() -> None:
    preview_dir = ROOT / "assets" / "icon"
    write(preview_dir / "app_icon_1024.png", render(1024, rounded=True))
    write(preview_dir / "app_icon_48.png", render(48, rounded=True))
    build_android()
    build_windows()
    build_ios()
    print("DONE")


if __name__ == "__main__":
    main()
