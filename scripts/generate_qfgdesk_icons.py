#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
QFGDesk 本地多尺寸品牌图标与横幅生成脚本
支持两种模式：
1. 默认模式：4x 超采样抗锯齿绘制现代深海蓝渐变 + 青蓝双环几何 'Q' 字高清图标及 QFGDesk 品牌横幅。
2. 自定义 Logo 模式：将高清透明底 PNG 命名为 `qfgdesk_logo.png` 放在仓库根目录后重新运行本脚本，自动转换全套本地 .ico / .png。
"""

import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
BRAND_NAME = "QFGDesk"


def _load_bold_font(size: int) -> ImageFont.FreeTypeFont:
    candidates = [
        "C:/Windows/Fonts/segoeuib.ttf",
        "C:/Windows/Fonts/arialbd.ttf",
        "C:/Windows/Fonts/calibrib.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    ]
    for path in candidates:
        if Path(path).exists():
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def render_default_icon(target_size: int = 512) -> Image.Image:
    """4x 超采样绘制 QFGDesk 高清品牌图标，缩放抗锯齿"""
    ss = target_size * 4
    img = Image.new("RGBA", (ss, ss), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    pad = int(ss * 0.045)
    radius = int(ss * 0.22)

    # 外层圆角深海蓝底板 (#0F172A)
    draw.rounded_rectangle(
        [(pad, pad), (ss - pad, ss - pad)],
        radius=radius,
        fill=(15, 23, 42, 255),
    )

    # 内层高亮科技青蓝描边 (#38BDF8)
    inner_pad = int(ss * 0.082)
    inner_radius = int(ss * 0.185)
    border_w = max(4, int(ss * 0.024))
    draw.rounded_rectangle(
        [(inner_pad, inner_pad), (ss - inner_pad, ss - inner_pad)],
        radius=inner_radius,
        outline=(56, 189, 248, 255),
        width=border_w,
    )

    # 中心几何 'Q' 圆环（纯白 #F8FAFC）
    cx, cy = ss // 2, int(ss * 0.485)
    r_outer = int(ss * 0.255)
    ring_w = int(ss * 0.088)
    draw.ellipse(
        [(cx - r_outer, cy - r_outer), (cx + r_outer, cy + r_outer)],
        outline=(248, 250, 252, 255),
        width=ring_w,
    )

    # 'Q' 右下角连接斜杠（科技亮青 #38BDF8 + 圆头端点）
    x1, y1 = int(ss * 0.565), int(ss * 0.555)
    x2, y2 = int(ss * 0.765), int(ss * 0.755)
    tail_w = int(ss * 0.088)
    draw.line([(x1, y1), (x2, y2)], fill=(56, 189, 248, 255), width=tail_w)
    cap_r = tail_w // 2
    for px, py in [(x1, y1), (x2, y2)]:
        draw.ellipse(
            [(px - cap_r, py - cap_r), (px + cap_r, py + cap_r)],
            fill=(56, 189, 248, 255),
        )

    # 右上角远程连接信号圆点装饰
    dot_r = int(ss * 0.028)
    dx, dy = int(ss * 0.76), int(ss * 0.24)
    draw.ellipse(
        [(dx - dot_r, dy - dot_r), (dx + dot_r, dy + dot_r)],
        fill=(56, 189, 248, 255),
    )

    return img.resize((target_size, target_size), Image.Resampling.LANCZOS)


def render_banner(icon_img: Image.Image, dark_mode: bool) -> Image.Image:
    """生成主界面左侧顶部品牌 Logo 横幅 (260x56)"""
    w, h = 260, 56
    ss = 2
    canvas = Image.new("RGBA", (w * ss, h * ss), (0, 0, 0, 0))
    icon_h = 40 * ss
    icon_resized = icon_img.resize((icon_h, icon_h), Image.Resampling.LANCZOS)
    icon_x = 14 * ss
    icon_y = (h * ss - icon_h) // 2
    canvas.paste(icon_resized, (icon_x, icon_y), icon_resized)

    draw = ImageDraw.Draw(canvas)
    font = _load_bold_font(28 * ss)
    text_color = (248, 250, 252, 255) if dark_mode else (15, 23, 42, 255)
    accent_color = (56, 189, 248, 255) if dark_mode else (2, 132, 199, 255)

    tx = icon_x + icon_h + 12 * ss
    bbox = draw.textbbox((0, 0), "QFG", font=font)
    text_h = bbox[3] - bbox[1]
    ty = (h * ss - text_h) // 2 - bbox[1]

    draw.text((tx, ty), "QFG", fill=accent_color, font=font)
    qfg_w = draw.textlength("QFG", font=font)
    draw.text((tx + qfg_w, ty), "Desk", fill=text_color, font=font)

    return canvas.resize((w, h), Image.Resampling.LANCZOS)


def render_portable_label() -> Image.Image:
    """生成单文件便携版首次解压弹窗标题图 (96x32)"""
    w, h = 96, 32
    ss = 4
    canvas = Image.new("RGBA", (w * ss, h * ss), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)
    font = _load_bold_font(17 * ss)
    bbox = draw.textbbox((0, 0), BRAND_NAME, font=font)
    tw = bbox[2] - bbox[0]
    th = bbox[3] - bbox[1]
    tx = (w * ss - tw) // 2 - bbox[0]
    ty = (h * ss - th) // 2 - bbox[1]
    draw.text((tx, ty), BRAND_NAME, fill=(255, 255, 255, 255), font=font)
    return canvas.resize((w, h), Image.Resampling.LANCZOS)


def main():
    custom_png = ROOT / "qfgdesk_logo.png"
    if custom_png.exists():
        print(f"[*] 检测到自定义 Logo: {custom_png.name}，正在生成全套本地图标...")
        master = Image.open(custom_png).convert("RGBA").resize((512, 512), Image.Resampling.LANCZOS)
    else:
        print("[*] 正在使用超采样矢量绘制生成 QFGDesk 全套本地高清图标...")
        master = render_default_icon(512)

    # 1. 生成包含 7 个标准图层的本地 Windows .ico (16/24/32/48/64/128/256)
    ico_sizes = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
    ico_base = master.resize((256, 256), Image.Resampling.LANCZOS)
    ico_targets = [
        ROOT / "res" / "icon.ico",
        ROOT / "res" / "tray-icon.ico",
        ROOT / "flutter" / "windows" / "runner" / "resources" / "app_icon.ico",
    ]
    for target in ico_targets:
        target.parent.mkdir(parents=True, exist_ok=True)
        ico_base.save(target, format="ICO", sizes=ico_sizes)
        print(f"  [+] ICO ({len(ico_sizes)} sizes): {target.relative_to(ROOT)} ({target.stat().st_size} bytes)")

    # 2. 生成全套 PNG 图标资源
    png_targets = {
        ROOT / "res" / "32x32.png": (32, 32),
        ROOT / "res" / "64x64.png": (64, 64),
        ROOT / "res" / "128x128.png": (128, 128),
        ROOT / "res" / "128x128@2x.png": (256, 256),
        ROOT / "res" / "icon.png": (512, 512),
        ROOT / "res" / "mac-icon.png": (512, 512),
        ROOT / "flutter" / "assets" / "icon.png": (256, 256),
    }
    for target, size in png_targets.items():
        target.parent.mkdir(parents=True, exist_ok=True)
        master.resize(size, Image.Resampling.LANCZOS).save(target, format="PNG")
        print(f"  [+] PNG {size[0]}x{size[1]}: {target.relative_to(ROOT)}")

    # 3. 生成主界面左上角明暗主题自适应品牌横幅与便携版解压标题图
    banner_light = render_banner(master, dark_mode=False)
    banner_dark = render_banner(master, dark_mode=True)
    for target, img in [
        (ROOT / "flutter" / "assets" / "logo.png", banner_light),
        (ROOT / "flutter" / "assets" / "logo_light.png", banner_light),
        (ROOT / "flutter" / "assets" / "logo_dark.png", banner_dark),
        (ROOT / "libs" / "portable" / "src" / "res" / "label.png", render_portable_label()),
    ]:
        target.parent.mkdir(parents=True, exist_ok=True)
        img.save(target, format="PNG")
        print(f"  [+] Banner {img.size[0]}x{img.size[1]}: {target.relative_to(ROOT)}")

    # 4. 生成 SVG 矢量图标（纯本地路径，无任何外部引用）
    svg_content = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">
  <rect x="12" y="12" width="232" height="232" rx="56" fill="#0F172A"/>
  <rect x="21" y="21" width="214" height="214" rx="47" fill="none" stroke="#38BDF8" stroke-width="6"/>
  <circle cx="128" cy="124" r="54" fill="none" stroke="#F8FAFC" stroke-width="22"/>
  <line x1="146" y1="142" x2="196" y2="192" stroke="#38BDF8" stroke-width="22" stroke-linecap="round"/>
  <circle cx="194" cy="62" r="7" fill="#38BDF8"/>
</svg>
"""
    for svg_target in [
        ROOT / "flutter" / "assets" / "icon.svg",
        ROOT / "res" / "logo.svg",
        ROOT / "res" / "scalable.svg",
    ]:
        if svg_target.parent.exists():
            svg_target.write_text(svg_content, encoding="utf-8")
            print(f"  [+] SVG: {svg_target.relative_to(ROOT)}")

    print("\n[OK] QFGDesk 全套本地图标与品牌资源生成完毕！")


if __name__ == "__main__":
    main()
