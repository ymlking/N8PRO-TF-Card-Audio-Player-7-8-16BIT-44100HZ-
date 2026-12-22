#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# 编译命令: pyinstaller --noconsole --onefile --name "N8PRO TF卡多功能音频播放生成工具" "N8PRO TF卡多功能音频播放生成工具.py"

import os
import subprocess
import sys
import shutil
import threading
import json
import tkinter as tk
import re
import wave
import unicodedata
from tkinter import ttk, filedialog, messagebox, scrolledtext

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    import tkinter.messagebox as msg
    msg.showerror("缺少依赖库", "请先运行：pip install pillow")
    sys.exit(1)

if getattr(sys, 'frozen', False):
    BASE_DIR = os.path.dirname(sys.executable)
else:
    BASE_DIR = os.path.dirname(os.path.abspath(__file__))

SRC_DIR = os.path.join(BASE_DIR, "src")
OUT_DIR = os.path.join(BASE_DIR, "N8PRO_Album")
FONT_FILE = os.path.join(SRC_DIR, "font.otf")

def get_tool_path(name):
    base = os.path.join(SRC_DIR, name)
    return base + ".exe" if os.path.exists(base + ".exe") else base

FFMPEG_CMD = get_tool_path("ffmpeg")
ASM6F_CMD = get_tool_path("asm6f")
SAMPLE_RATE = 44100              # 标准 44100 Hz
BYTES_PER_SEC = SAMPLE_RATE * 2  # 16-bit 单声道 = 88200 字节/秒
LYRIC_TICK_BYTES = 4096          # 1 Tick = 4096 字节 = 46.44 ms
LYRIC_LEAD_COMP_SEC = 0.035      # 补偿硬件 4KB FIFO 约 35ms 预缓冲提前量
MAX_1KB_BLOCKS = 7680            # N8 Pro CHR-ROM 安全上限: 7.5MB
MAX_LYRIC_PRG_BANKS = 3          # 3 x 16KB = 48KB PRG 歌词索引区 ($80/$82/$84)
WIN95_BG = "#D4D0C8"
CREATE_NO_WINDOW = 0x08000000 if sys.platform == 'win32' else 0

def normalize_mixed_text(text):
    """将全角字母、数字、空格及常见标点转为半角，保留汉字（仅用于歌手/歌名）"""
    if not text:
        return ""
    text = unicodedata.normalize('NFKC', text)
    punct_map = str.maketrans({
        '—': '-', '－': '-', '～': '~',
        '“': '"', '”': '"', '‘': "'", '’': "'",
        '，': ',', '。': '.', '！': '!', '？': '?',
        '：': ':', '；': ';', '【': '[', '】': ']'
    })
    return text.translate(punct_map)

def find_lrc_path(audio_path):
    base = os.path.splitext(audio_path)[0]
    for ext in (".lrc", ".LRC", ".Lrc"):
        p = base + ext
        if os.path.exists(p):
            return p
    return None

def parse_lrc_file(lrc_path, collisions_out=None):
    raw_text = None
    for enc in ("utf-8-sig", "utf-8", "gb18030", "gbk", "big5"):
        try:
            with open(lrc_path, "r", encoding=enc) as f:
                raw_text = f.read()
            break
        except UnicodeDecodeError:
            continue
    if not raw_text:
        return []

    ts_re = re.compile(r"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]")
    tick_map = {}
    for line in raw_text.splitlines():
        matches = list(ts_re.finditer(line))
        if not matches:
            continue
        text = ts_re.sub("", line).strip()
        if not text.replace("\u3000", "").strip():
            continue
        for m in matches:
            mm = int(m.group(1))
            ss = int(m.group(2))
            frac = m.group(3)
            ms = 0.0
            if frac is not None:
                if len(frac) == 1:
                    ms = int(frac) * 0.1
                elif len(frac) == 2:
                    ms = int(frac) * 0.01
                else:
                    ms = int(frac[:3]) * 0.001
            total_sec = mm * 60.0 + ss + ms
            eff_sec = max(0.0, total_sec - LYRIC_LEAD_COMP_SEC)
            tick = int(round(eff_sec * BYTES_PER_SEC / LYRIC_TICK_BYTES))
            if tick < 0:
                tick = 0
            elif tick > 0x1FFFE:
                tick = 0x1FFFE
            ts_str = m.group(0)
            if tick in tick_map and collisions_out is not None:
                old_ts, old_text = tick_map[tick]
                collisions_out.append((old_ts, old_text, ts_str, text))
            tick_map[tick] = (ts_str, text)

    return sorted(((k, v[1]) for k, v in tick_map.items()), key=lambda kv: kv[0])

def check_lyric_truncation(text, max_px=240):
    total_w = 0
    kept = []
    for char in text:
        w = 8 if ord(char) < 128 else 16
        if total_w + w > max_px:
            return True, "".join(kept)
        kept.append(char)
        total_w += w
    return False, text

def collect_lrc_issues(tracks, start_idx=1):
    logs = []
    trunc_cnt = 0
    coll_cnt = 0
    for offset, t in enumerate(tracks):
        lrc_path = find_lrc_path(t['path'])
        if not lrc_path:
            continue
        t_num = start_idx + offset
        t_name = t.get('orig_name') or t.get('title') or f"曲目{t_num:03d}"
        collisions = []
        parsed = parse_lrc_file(lrc_path, collisions)
        for old_ts, old_txt, new_ts, new_txt in collisions:
            coll_cnt += 1
            logs.append((
                f"  [间隔过短覆盖] {t_num:03d}《{t_name}》 {old_ts}{old_txt}  被  {new_ts}{new_txt}  覆盖 (要求间隔>=0.05s)",
                "warn"
            ))
        for tick, line_text in parsed:
            is_trunc, kept_text = check_lyric_truncation(line_text, 240)
            if is_trunc:
                trunc_cnt += 1
                sec = int(round(tick * LYRIC_TICK_BYTES / float(BYTES_PER_SEC)))
                logs.append((
                    f"  [歌词截断] {t_num:03d}《{t_name}》 [{sec//60:02d}:{sec%60:02d}] {line_text}  ==>  {kept_text}",
                    "error"
                ))
    return logs, trunc_cnt, coll_cnt

def core_process_audio(tracks, normalize_enabled, global_lufs, channel_mode, logger):
    if normalize_enabled:
        logger(f"[+] 正在转换音频 (双次处理 R128 均衡模式 -> 44100Hz 16-bit s16le)...")
    else:
        logger(f"[+] 正在转换音频 (标准物理增益模式 -> 44100Hz 16-bit s16le)...")
        
    is_255 = len(tracks) > 99
    
    for index, t in enumerate(tracks):
        track_num = index + 1
        pcm_name = f"TRK{track_num:03d}.PCM" if is_255 else f"TRACK{track_num:02d}.PCM"
        out_pcm = os.path.join(SRC_DIR, pcm_name)
        input_file = t['path']

        af_list = []
        if channel_mode == "仅左声道":
            af_list.append("pan=mono|c0=FL")
        elif channel_mode == "仅右声道":
            af_list.append("pan=mono|c0=FR")

        if normalize_enabled:
            logger(f"  -> {track_num:03d} 扫描中...")
            pass1_filter_list = af_list + [f"loudnorm=I={global_lufs}:TP=-1.0:LRA=11:print_format=json"]
            pass1_cmd = [
                FFMPEG_CMD, "-y", "-i", input_file,
                "-filter:a", ",".join(pass1_filter_list),
                "-f", "null", "-"
            ]
            
            res = subprocess.run(
                pass1_cmd, 
                stdout=subprocess.PIPE, 
                stderr=subprocess.PIPE, 
                creationflags=CREATE_NO_WINDOW
            )
            
            try:
                if res.stderr:
                    stderr_text = res.stderr.decode('utf-8', errors='ignore')
                else:
                    stderr_text = ""
                
                json_start = stderr_text.rfind("{")
                json_end = stderr_text.rfind("}") + 1
                
                if json_start == -1 or json_end == 0:
                    if res.stderr:
                        stderr_text = res.stderr.decode('gbk', errors='ignore')
                        json_start = stderr_text.rfind("{")
                        json_end = stderr_text.rfind("}") + 1
                    
                if json_start == -1:
                    raise ValueError("未找到响度统计数据")
                    
                stats = json.loads(stderr_text[json_start:json_end])
                                
                logger(f"  -> {track_num:03d} 应用线性响度均衡 ({global_lufs} LUFS)")
                loudnorm_filter = (
                    f"loudnorm=I={global_lufs}:TP=-1.0:LRA=11:"
                    f"measured_I={stats['input_i']}:"
                    f"measured_LRA={stats['input_lra']}:"
                    f"measured_TP={stats['input_tp']}:"
                    f"measured_thresh={stats['input_thresh']}:"
                    f"offset={stats['target_offset']}"
                )
                final_filter_list = af_list + [loudnorm_filter]
                final_cmd = [
                    FFMPEG_CMD, "-y", "-i", input_file,
                    "-filter:a", ",".join(final_filter_list),
                    "-f", "s16le", "-ac", "1", "-ar", str(SAMPLE_RATE), "-c:a", "pcm_s16le", out_pcm
                ]
            except Exception as e:
                logger(f"  [!] {track_num:03d} 扫描失败，降级为单次处理: {e}", "warn")
                fallback_filter_list = af_list + [f"loudnorm=I={global_lufs}:TP=-1.0:LRA=11"]
                final_cmd = [
                    FFMPEG_CMD, "-y", "-i", input_file,
                    "-filter:a", ",".join(fallback_filter_list),
                    "-f", "s16le", "-ac", "1", "-ar", str(SAMPLE_RATE), "-c:a", "pcm_s16le", out_pcm
                ]
        else:
            gain = t.get('gain', 1.0)
            
            if gain == 1.0:
                logger(f"  -> {track_num:03d} 原音直转中...")
            else:
                logger(f"  -> {track_num:03d} 物理增益转换中 (Gain: {gain}x)...")
                
            final_cmd = [FFMPEG_CMD, "-y", "-i", input_file]
            non_norm_af = []
            if gain != 1.0:
                non_norm_af.append(f"volume={gain}")
            non_norm_af.extend(af_list)
            
            if non_norm_af:
                final_cmd.extend(["-filter:a", ",".join(non_norm_af)])
            final_cmd.extend(["-f", "s16le", "-ac", "1", "-ar", str(SAMPLE_RATE), "-c:a", "pcm_s16le", out_pcm])

        subprocess.run(final_cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=CREATE_NO_WINDOW)
        
        if os.path.exists(out_pcm):
            actual_bytes = os.path.getsize(out_pcm)
            if actual_bytes % 2 != 0:
                with open(out_pcm, 'ab') as f: f.write(b'\x00')
                actual_bytes += 1
            if actual_bytes < 512:
                with open(out_pcm, 'ab') as f: f.write(b'\x00' * (512 - actual_bytes))
                actual_bytes = 512
            t['file_size'] = actual_bytes
            t['duration'] = actual_bytes // BYTES_PER_SEC
        else:
            t['file_size'] = 0

def extract_2bpp_planar(img_block):
    pixels = img_block.load()
    plane0, plane1 = bytearray(8), bytearray(8)
    for y in range(8):
        for x in range(8):
            if pixels[x, y] > 128:
                plane0[y] |= (1 << (7 - x))
                plane1[y] |= (1 << (7 - x))
    return plane0 + plane1

def safe_draw_char(char, font, box_w, box_h):
    is_ascii = ord(char) < 128
    if is_ascii:
        res = Image.new('L', (box_w, box_h), 0)
        draw = ImageDraw.Draw(res)
        try: w = int(draw.textlength(char, font=font))
        except AttributeError: w = draw.textsize(char, font=font)[0]
        x = (box_w - w) // 2
        y = 0 
        draw.text((x, y), char, font=font, fill=255)
        return res
    else:
        temp = Image.new('L', (32, 32), 0)
        ImageDraw.Draw(temp).text((8, 8), char, font=font, fill=255)
        bbox = temp.getbbox()
        res = Image.new('L', (box_w, box_h), 0)
        if bbox:
            c = temp.crop(bbox)
            if c.width > box_w: c = c.crop((0, 0, box_w, c.height))
            if c.height > box_h: c = c.crop((0, 0, c.width, box_h))
            x = (box_w - c.width) // 2
            y = (box_h - c.height) // 2
            res.paste(c, (x, y))
        return res

def render_lyric_1kb(text, font_zh, font_en):
    canvas = Image.new('L', (240, 16), 0)
    glyphs = []
    total_w = 0
    for char in text:
        if char == '\u3000':
            w = 16
            img = Image.new('L', (16, 16), 0)
        elif ord(char) < 128:
            w = 8
            img = Image.new('L', (8, 16), 0) if char == ' ' else safe_draw_char(char, font_en, 8, 16)
        else:
            w = 16
            img = safe_draw_char(char, font_zh, 16, 16)
        if total_w + w > 240:
            break
        glyphs.append((w, img))
        total_w += w

    cursor_x = (240 - total_w) // 2
    for w, img in glyphs:
        canvas.paste(img, (cursor_x, 0))
        cursor_x += w

    # 1KB = 64 Tiles: Tile $00..$03 留空(左右8px边距用$00), $04..$3F 放满 15 汉字 (64+960=1024B)
    block = bytearray(64)
    for block_idx in range(15):
        bx = block_idx * 16
        for ty in range(2):
            for tx in range(2):
                tile = canvas.crop((bx + tx * 8, ty * 8, bx + tx * 8 + 8, ty * 8 + 8))
                block.extend(extract_2bpp_planar(tile))
    return bytes(block)

def core_preflight_check(tracks, lyric_mode, logger):
    """压制前置全量体检：在清空输出目录和启动 FFmpeg 之前拦截所有可预知错误"""
    mode_tag = "源文件 / 占用 / 歌词容量" if lyric_mode else "源文件 / 占用 (纯净无歌词版)"
    logger(f"[+] 正在执行压制前置体检 ({mode_tag})...")

    if not tracks:
        logger("[!] 预检失败: 播放列表为空！", "error")
        return False
    if len(tracks) > 254:
        logger(f"[!] 预检失败: 曲目数 ({len(tracks)}) 超出 254 首上限！", "error")
        return False

    for label, path in [
        ("FFmpeg", FFMPEG_CMD),
        ("asm6f", ASM6F_CMD),
        ("字库 font.otf", FONT_FILE),
        ("主汇编源码 src/main.asm", os.path.join(SRC_DIR, "main.asm")),
    ]:
        if not os.path.exists(path):
            logger(f"[!] 预检失败: 缺少必要文件 {label} ({path})！", "error")
            return False

    for fname in ("Album.nes", "Album.rbf"):
        target_fp = os.path.join(OUT_DIR, fname)
        if os.path.exists(target_fp):
            try:
                os.rename(target_fp, target_fp)
            except PermissionError:
                logger(f"[!] 预检失败: N8PRO_Album/{fname} 正被模拟器或其他程序占用，请先关闭后再烧录！", "error")
                return False
            except OSError:
                pass

    next_1kb_bank = 1025
    lyric_dedup = {}
    prg_bank_used = [4] + [0] * (MAX_LYRIC_PRG_BANKS - 1)  # Bank 0 开头 4 字节共享空白哨兵
    cur_prg_bank_idx = 0
    lrc_track_cnt = 0
    lrc_total_lines = 0

    for idx, t in enumerate(tracks):
        t_num = idx + 1
        t_path = t.get("path", "")
        t_name = t.get("orig_name") or t.get("title") or f"曲目{t_num:03d}"

        if not os.path.exists(t_path):
            logger(f"[!] 预检失败: 曲目 {t_num:03d}《{t_name}》原文件不存在 -> {t_path}", "error")
            return False
        if t.get("duration", 0) >= 5999:
            logger(f"[!] 预检失败: 曲目 {t_num:03d}《{t_name}》时长超限 (>=99:59)，拒绝压制！", "error")
            return False

        if not lyric_mode:
            continue
        lrc_path = find_lrc_path(t_path)
        if not lrc_path:
            continue
        parsed = parse_lrc_file(lrc_path)
        if not parsed:
            continue

        for _, line_text in parsed:
            if line_text not in lyric_dedup:
                if next_1kb_bank >= MAX_1KB_BLOCKS:
                    logger(
                        f"[!] 预检中止: 曲目 {t_num:03d}《{t_name}》处去重歌词已超出 CHR-ROM 7.5MB 安全上限 "
                        f"({MAX_1KB_BLOCKS - 1025} 句)，请精简曲目或歌词！",
                        "error",
                    )
                    return False
                lyric_dedup[line_text] = next_1kb_bank
                next_1kb_bank += 1
            lrc_total_lines += 1

        table_len = len(parsed) * 4 + 4
        if table_len > 16384:
            logger(
                f"[!] 预检中止: 曲目 {t_num:03d}《{t_name}》歌词条目 ({len(parsed)} 句) 超过单 Bank 16KB 上限 (4095 句)，请检查 .lrc 文件！",
                "error",
            )
            return False

        if prg_bank_used[cur_prg_bank_idx] + table_len > 16384:
            cur_prg_bank_idx += 1
        if cur_prg_bank_idx >= MAX_LYRIC_PRG_BANKS:
            logger(
                f"[!] 预检中止: 曲目 {t_num:03d}《{t_name}》处 PRG 歌词索引区已超出 48KB 上限，请减少带歌词曲目！",
                "error",
            )
            return False

        prg_bank_used[cur_prg_bank_idx] += table_len
        lrc_track_cnt += 1

    if lyric_mode:
        dedup_cnt = next_1kb_bank - 1025
        max_dedup = MAX_1KB_BLOCKS - 1025
        prg_used_bytes = sum(prg_bank_used)
        max_prg_bytes = MAX_LYRIC_PRG_BANKS * 16384
        used_banks = cur_prg_bank_idx + 1 if lrc_track_cnt > 0 else 0
        logger(
            f"[OK] 前置体检通过 (动态歌词版): {len(tracks)} 首音频 ({lrc_track_cnt} 首 LRC, 共 {lrc_total_lines} 句) | "
            f"CHR 去重字模 {dedup_cnt}/{max_dedup} ({dedup_cnt * 100.0 / max_dedup:.1f}%) | "
            f"PRG 索引 {used_banks}/{MAX_LYRIC_PRG_BANKS} Bank ({prg_used_bytes}/{max_prg_bytes}B, {prg_used_bytes * 100.0 / max_prg_bytes:.1f}%)"
        )
    else:
        chr_mode = "1MB (254首模式)" if len(tracks) > 99 else "512KB (99首模式)"
        logger(f"[OK] 前置体检通过 (纯净无歌词版): 共 {len(tracks)} 首音频 | CHR 母带规格: {chr_mode}")
    return True


def core_build_rom_data(tracks, lyric_mode, logger):
    if lyric_mode:
        logger("[+] 正在启动 16/8/7-Bit 活字印刷与 46.44ms 歌词印制引擎 (动态歌词版)...")
    else:
        logger("[+] 正在启动 16/8/7-Bit 活字印刷引擎 (纯净无歌词版: 上半区居中)...")
    y_off = 0 if lyric_mode else 1
    row_off = 0x00 if lyric_mode else 0x20
    font_zh = ImageFont.truetype(FONT_FILE, 16)
    font_en = ImageFont.truetype(FONT_FILE, 16)
    is_255 = len(tracks) > 99

    static_tile_dict = {bytes(16): 0}
    static_tiles = bytearray(16)
    static_tile_idx = 1
    char_to_id_top = {}
    char_to_id_bot = {}
    used_ascii = " +/0123456789:[]ABCDEFILMNOPRSTY"

    for char in used_ascii:
        if char == ' ': 
            char_to_id_top[' '] = 0
            char_to_id_bot[' '] = 0
            continue
        img = safe_draw_char(char, font_en, 8, 16)
        top_data = extract_2bpp_planar(img.crop((0, 0, 8, 8)))
        if bytes(top_data) not in static_tile_dict:
            static_tile_dict[bytes(top_data)] = static_tile_idx
            static_tiles.extend(top_data)
            static_tile_idx += 1
        char_to_id_top[char] = static_tile_dict[bytes(top_data)]
        
        bot_data = extract_2bpp_planar(img.crop((0, 8, 8, 16)))
        if bytes(bot_data) not in static_tile_dict:
            static_tile_dict[bytes(bot_data)] = static_tile_idx
            static_tiles.extend(bot_data)
            static_tile_idx += 1
        char_to_id_bot[char] = static_tile_dict[bytes(bot_data)]

    zh_labels = ["歌手", "歌名", "时间", "曲目", "音质", "状态", "模式", "播", "放", "停", "止", "切", "换", "频", "器", "卡"]
    zh_status = ["待机", "播放", "暂停", "顺序播放", "循环播放", "单曲播放", "单曲循环", "随机播放"]
    used_zh = set()
    for t in zh_labels + zh_status:
        for c in t: used_zh.add(c)
    used_zh = "".join(sorted(list(used_zh)))

    zh_char_tiles = {}
    for char in used_zh:
        img = safe_draw_char(char, font_zh, 16, 16)
        tiles = []
        for ty in range(2):
            for tx in range(2):
                block = img.crop((tx*8, ty*8, tx*8+8, ty*8+8))
                b_data = extract_2bpp_planar(block)
                if bytes(b_data) not in static_tile_dict:
                    static_tile_dict[bytes(b_data)] = static_tile_idx
                    static_tiles.extend(b_data)
                    static_tile_idx += 1
                tiles.append(static_tile_dict[bytes(b_data)])
        zh_char_tiles[char] = tiles

    status_macros = {}
    for word in zh_status:
        ids = []
        for char in word: ids.extend([zh_char_tiles[char][0], zh_char_tiles[char][1]])
        for char in word: ids.extend([zh_char_tiles[char][2], zh_char_tiles[char][3]])
        status_macros[word] = ids

    line_img = Image.new('L', (8, 8), 0)
    ImageDraw.Draw(line_img).line((0, 3, 8, 3), fill=255, width=1)
    line_data = extract_2bpp_planar(line_img)
    if bytes(line_data) not in static_tile_dict:
        static_tile_dict[bytes(line_data)] = static_tile_idx
        static_tiles.extend(line_data)
        static_tile_idx += 1
    line_tile = static_tile_dict[bytes(line_data)]

    static_padded = bytearray(static_tiles)
    if len(static_padded) < 2816: static_padded.extend(bytearray(2816 - len(static_padded)))

    # Nametable: 歌词版上半区位于 Y=2..18 (留出 Y=20..21 歌词带); 无歌词版下移 1 行位于 Y=3..19 居中对齐
    nametable = bytearray(960)
    for tx in range(1, 31): nametable[(4 + y_off)*32 + tx] = line_tile

    def write_mixed_text(x, y, text):
        curr_x = x
        for char in text:
            if char in zh_char_tiles:
                t = zh_char_tiles[char]
                nametable[y*32 + curr_x] = t[0]; nametable[y*32 + curr_x + 1] = t[1]
                nametable[(y+1)*32 + curr_x] = t[2]; nametable[(y+1)*32 + curr_x + 1] = t[3]
                curr_x += 2
            elif char in char_to_id_top:
                nametable[y*32 + curr_x] = char_to_id_top[char]; nametable[(y+1)*32 + curr_x] = char_to_id_bot[char]
                curr_x += 1
            else:
                curr_x += 1

    write_mixed_text(3, 2 + y_off, "N8PRO MMC5 TF卡音频播放器") 
    write_mixed_text(3, 5 + y_off, "歌手:")
    write_mixed_text(3, 7 + y_off, "歌名:")
    write_mixed_text(3, 9 + y_off, "时间:")
    write_mixed_text(3, 11 + y_off, "曲目:")
    write_mixed_text(3, 13 + y_off, "音质:")
    write_mixed_text(3, 15 + y_off, "状态:")
    write_mixed_text(3, 17 + y_off, "模式:")
    write_mixed_text(1, 23, " [+]切歌 [A]播放/暂停 [B]停止 ")
    write_mixed_text(1, 25, "[SEL]播放模式  [START]音质切换")

    if tracks:
        t1_dur = tracks[0]['duration']
        m = t1_dur // 60
        s = t1_dur % 60
        max_t = len(tracks)
        write_mixed_text(9, 9 + y_off, f"00:00/{m:02d}:{s:02d}")
        if is_255:
            write_mixed_text(9, 11 + y_off, f"001/{max_t:03d}")
        else:
            write_mixed_text(9, 11 + y_off, f"01/{max_t:02d}")
        write_mixed_text(9, 13 + y_off, "16 BIT")
        write_mixed_text(9, 15 + y_off, "播放")    
        write_mixed_text(9, 17 + y_off, "顺序播放")

    for i in range(10):
        nametable[(5 + y_off)*32 + 9 + i*2] = 0xB0 + i*4; nametable[(5 + y_off)*32 + 10 + i*2] = 0xB1 + i*4
        nametable[(6 + y_off)*32 + 9 + i*2] = 0xB2 + i*4; nametable[(6 + y_off)*32 + 10 + i*2] = 0xB3 + i*4
    for i in range(10):
        nametable[(7 + y_off)*32 + 9 + i*2] = 0xD8 + i*4; nametable[(7 + y_off)*32 + 10 + i*2] = 0xD9 + i*4
        nametable[(8 + y_off)*32 + 9 + i*2] = 0xDA + i*4; nametable[(8 + y_off)*32 + 10 + i*2] = 0xDB + i*4

    # 硬件歌词带 (Y=20..21): 仅动态歌词版写入字模索引，无歌词版保持 $00 空白
    if lyric_mode:
        for i in range(15):
            nametable[20*32 + 1 + i*2] = 0x04 + i*4; nametable[20*32 + 2 + i*2] = 0x05 + i*4
            nametable[21*32 + 1 + i*2] = 0x06 + i*4; nametable[21*32 + 2 + i*2] = 0x07 + i*4

    with open(os.path.join(SRC_DIR, "ui_nametable.bin"), "wb") as f: f.write(nametable)

    def get_text_pixels(text, max_chars=10):
        text = normalize_mixed_text(text)
        canvas = Image.new('L', (160, 16), 0)
        cursor_x = 0
        for char in text:
            if char == '\u3000': 
                w = 16; char_img = Image.new('L', (16, 16), 0)
            elif ord(char) < 128:
                w = 8; char_img = Image.new('L', (8, 16), 0) if char == ' ' else safe_draw_char(char, font_en, 8, 16)
            else:
                w = 16; char_img = safe_draw_char(char, font_zh, 16, 16)
            if cursor_x + w > 160: break
            canvas.paste(char_img, (cursor_x, 0))
            cursor_x += w
        pixel_data = bytearray()
        for block_idx in range(10):
            block_x = block_idx * 16
            for ty in range(2):
                for tx in range(2):
                    tile_x = block_x + tx * 8; tile_y = ty * 8
                    tile = canvas.crop((tile_x, tile_y, tile_x + 8, tile_y + 8))
                    pixel_data.extend(extract_2bpp_planar(tile))
        return pixel_data

    # 曲目 UI 字模 (每首 4KB)
    chr_rom = bytearray()
    for t in tracks:
        chr_rom.extend(static_padded)
        chr_rom.extend(get_text_pixels(t['artist'], 10) + get_text_pixels(t['title'], 10))
    if not chr_rom:
        chr_rom.extend(static_padded)
        chr_rom.extend(bytearray(1280))

    # 48KB PRG 歌词索引区 (3 x 16KB Bank, MMC5_PRG_1 = $80 / $82 / $84)
    # Bank 0 偏移 0 ($8000) 放 4 字节空白哨兵: Tick=$1FFFF, Bank=$0400 -> FF FF 00 C4
    lyric_prg_banks = [bytearray(b'\xFF\xFF\x00\xC4'), bytearray(), bytearray()]
    cur_prg_bank_idx = 0
    track_lyric_entries = []  # (prg_reg_val, addr_16)
    next_1kb_bank = 1025
    lyric_dedup = {}
    lrc_track_cnt = 0
    lrc_total_lines = 0

    if lyric_mode:
        # 动态歌词版: 前 1MB 固定放曲目 UI 字模，1MB 处 (Block 1024 = $0400) 放 1KB 空白歌词块
        if len(chr_rom) < 1048576:
            chr_rom.extend(bytearray(1048576 - len(chr_rom)))
        chr_rom.extend(bytearray(1024))

        for idx, t in enumerate(tracks):
            lrc_path = find_lrc_path(t['path'])
            if not lrc_path:
                track_lyric_entries.append((0x80, 0x8000))
                continue

            parsed = parse_lrc_file(lrc_path)
            if not parsed:
                track_lyric_entries.append((0x80, 0x8000))
                continue

            table_bytes = bytearray()
            for tick, line_text in parsed:
                if line_text in lyric_dedup:
                    bnk = lyric_dedup[line_text]
                else:
                    if next_1kb_bank >= MAX_1KB_BLOCKS:
                        logger(f"[!] 编译中止: 曲目 {idx+1:03d} 处去重歌词已超出 CHR-ROM 7.5MB 安全上限 ({MAX_1KB_BLOCKS - 1025} 句)，请精简曲目或歌词！", "error")
                        return False
                    chr_rom.extend(render_lyric_1kb(line_text, font_zh, font_en))
                    bnk = next_1kb_bank
                    lyric_dedup[line_text] = bnk
                    next_1kb_bank += 1

                # 4 字节条目: Tick_L, Tick_H, Bank_L, ($80 | (Tick_16 << 6) | Bank_H[4:0])
                b0 = tick & 0xFF
                b1 = (tick >> 8) & 0xFF
                b2 = bnk & 0xFF
                b3 = 0x80 | (((tick >> 16) & 0x01) << 6) | ((bnk >> 8) & 0x1F)
                table_bytes.extend((b0, b1, b2, b3))
                lrc_total_lines += 1

            # 结束哨兵: Tick=$1FFFF, Bank=$0400
            table_bytes.extend(b'\xFF\xFF\x00\xC4')

            if len(table_bytes) > 16384:
                logger(f"[!] 编译中止: 曲目 {idx+1:03d} 歌词条目超过单 Bank 16KB 上限 (4095 句)，请检查 .lrc 文件！", "error")
                return False

            if len(lyric_prg_banks[cur_prg_bank_idx]) + len(table_bytes) > 16384:
                cur_prg_bank_idx += 1

            if cur_prg_bank_idx >= MAX_LYRIC_PRG_BANKS:
                logger(f"[!] 编译中止: 曲目 {idx+1:03d} 处 PRG 歌词索引区已超出 48KB 上限，请减少带歌词曲目！", "error")
                return False

            offset = len(lyric_prg_banks[cur_prg_bank_idx])
            lyric_prg_banks[cur_prg_bank_idx].extend(table_bytes)
            prg_reg_val = 0x80 + cur_prg_bank_idx * 2
            track_lyric_entries.append((prg_reg_val, 0x8000 + offset))
            lrc_track_cnt += 1
    else:
        # 纯净无歌词版: 按曲目数对齐到 512KB (<=99首) 或 1MB (>99首)
        target_chr_size = 1048576 if is_255 else 524288
        if len(chr_rom) < target_chr_size:
            chr_rom.extend(bytearray(target_chr_size - len(chr_rom)))
        track_lyric_entries = [(0x80, 0x8000)] * len(tracks)

    # 导出 48KB 歌词 PRG 索引区 (3 x 16KB)
    lyric_prg_bin = bytearray()
    for b in lyric_prg_banks:
        if len(b) < 16384:
            b.extend(bytearray(16384 - len(b)))
        lyric_prg_bin.extend(b[:16384])
    with open(os.path.join(SRC_DIR, "lyric_banks.bin"), "wb") as f:
        f.write(lyric_prg_bin)

    # CHR-ROM 对齐到 8KB 边界
    if len(chr_rom) % 8192 != 0:
        chr_rom.extend(bytearray(8192 - (len(chr_rom) % 8192)))
    chr_8k_cnt = len(chr_rom) // 8192
    with open(os.path.join(SRC_DIR, "chrrom.chr"), "wb") as f:
        f.write(chr_rom)

    if lyric_mode:
        logger(f"[+] CHR-ROM 母带印制完成: {len(chr_rom)//1024}KB ({chr_8k_cnt}x8KB) | 载入 {lrc_track_cnt} 首 LRC, 共 {lrc_total_lines} 句 (去重字模 {next_1kb_bank - 1025} 块)")
    else:
        logger(f"[+] CHR-ROM 母带印制完成 (纯净无歌词版): {len(chr_rom)//1024}KB ({chr_8k_cnt}x8KB)")

    logger("[+] 正在写入双模式架构智能常数表...")
    with open(os.path.join(SRC_DIR, "build_config.inc"), "w", encoding="utf-8") as f:
        f.write(f"ROM_IS_255_MODE = {1 if is_255 else 0}\n")
        f.write(f"ROM_LYRIC_MODE = {1 if lyric_mode else 0}\n")
        f.write(f"UI_ROW_OFF = ${row_off:02X}\n")
        f.write(f"ROM_TOTAL_TRACKS = ${len(tracks):02X}\n")
        f.write(f"ROM_CHR_8K_LO = ${chr_8k_cnt & 0xFF:02X}\n")
        f.write(f"ROM_CHR_8K_HI_NIB = ${((chr_8k_cnt >> 8) & 0x0F) << 4:02X}\n\n")

    with open(os.path.join(SRC_DIR, "track_meta.inc"), "w", encoding="utf-8") as f:
        f.write("; === 32-Bit 静态文件大小查表 (1-based index) ===\n")
        for byte_idx in range(4):
            f.write(f"Table_FileSize_{byte_idx}:\n")
            f.write("    .byte $00 ; [Index 0] 安全占位符\n")
            for t in tracks:
                size = t.get('file_size', 0)
                b = (size >> (8 * byte_idx)) & 0xFF
                f.write(f"    .byte ${b:02X}\n")
            f.write("\n")

        f.write("; === 歌词索引入口表 (1-based index, MMC5 PRG Mode 1 $8000-$BFFF) ===\n")
        f.write("Table_Lyric_Bank:\n    .byte $80\n")
        for prg_reg, _ in track_lyric_entries:
            f.write(f"    .byte ${prg_reg:02X}\n")
        f.write("\nTable_Lyric_PtrL:\n    .byte $00\n")
        for _, addr in track_lyric_entries:
            f.write(f"    .byte ${addr & 0xFF:02X}\n")
        f.write("\nTable_Lyric_PtrH:\n    .byte $80\n")
        for _, addr in track_lyric_entries:
            f.write(f"    .byte ${(addr >> 8) & 0xFF:02X}\n")
        f.write("\n")

    with open(os.path.join(SRC_DIR, "ui_numbers.inc"), "w", encoding="utf-8") as f:
        # 动态时间地址: 歌词版 Y=9..10 ($5D29/$5D49); 无歌词版下移 1 行 Y=10..11 ($5D49/$5D69)
        f.write(f"ADDR_MIN_T_TOP = ${0x5D29 + row_off:04X}\nADDR_MIN_U_TOP = ${0x5D2A + row_off:04X}\nADDR_SEC_T_TOP = ${0x5D2C + row_off:04X}\nADDR_SEC_U_TOP = ${0x5D2D + row_off:04X}\n")
        f.write(f"ADDR_MIN_T_BOT = ${0x5D49 + row_off:04X}\nADDR_MIN_U_BOT = ${0x5D4A + row_off:04X}\nADDR_SEC_T_BOT = ${0x5D4C + row_off:04X}\nADDR_SEC_U_BOT = ${0x5D4D + row_off:04X}\n\n")

        max_val = 255 if is_255 else 99
        
        f.write("; --- ASCII Tables for ARM SDC ---\n")
        f.write("Table_Ascii_Hunds:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${ord(str(i).zfill(3)[0]):02X}\n")
        f.write("Table_Ascii_Tens:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${ord(str(i).zfill(3 if is_255 else 2)[-2]):02X}\n")
        f.write("Table_Ascii_Ones:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${ord(str(i).zfill(3 if is_255 else 2)[-1]):02X}\n\n")

        f.write("; --- UI Tile Tables ---\n")
        f.write("Table_Hunds_Top:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${char_to_id_top[str(i).zfill(3)[0]]:02X}\n")
        f.write("Table_Hunds_Bot:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${char_to_id_bot[str(i).zfill(3)[0]]:02X}\n")
        f.write("Table_Tens_Top:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${char_to_id_top[str(i).zfill(3 if is_255 else 2)[-2]]:02X}\n")
        f.write("Table_Tens_Bot:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${char_to_id_bot[str(i).zfill(3 if is_255 else 2)[-2]]:02X}\n")
        f.write("Table_Ones_Top:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${char_to_id_top[str(i).zfill(3 if is_255 else 2)[-1]]:02X}\n")
        f.write("Table_Ones_Bot:\n")
        for i in range(max_val + 1): f.write(f"    .byte ${char_to_id_bot[str(i).zfill(3 if is_255 else 2)[-1]]:02X}\n\n")

        char_names = {
            '/': 'SLASH', ':': 'COLON', ' ': 'SPACE', 
            'B': 'B', 'I': 'I', 'T': 'T',
            'S': 'S', 'Y': 'Y', 'P': 'P', 'A': 'A', 
            'L': 'L', 'N': 'N', 'C': 'C', 'D': 'D', 'E': 'E'
        } 
        for char in "/: BITSYPALNCDE":
            f.write(f"TILE_{char_names[char]}_TOP = ${char_to_id_top[char]:02X}\n")
            f.write(f"TILE_{char_names[char]}_BOT = ${char_to_id_bot[char]:02X}\n")
        f.write(f"\nTILE_NUM_7_TOP = ${char_to_id_top['7']:02X}\nTILE_NUM_7_BOT = ${char_to_id_bot['7']:02X}\n")
        f.write(f"TILE_NUM_8_TOP = ${char_to_id_top['8']:02X}\nTILE_NUM_8_BOT = ${char_to_id_bot['8']:02X}\n\n")
        for key, ids in status_macros.items():
            f.write(f"; --- 状态 [{key}] ---\n")
            for i in range(len(ids)): f.write(f"STAT_{key}_{i} = ${ids[i]:02X}\n")

    return True

def core_compile_rom(logger):
    logger("[+] 开始智能分支汇编...")
    out_nes = os.path.join(SRC_DIR, "Album.nes")
    if os.path.exists(out_nes): os.remove(out_nes)
    result = subprocess.run([ASM6F_CMD, "main.asm", "Album.nes"], cwd=SRC_DIR, capture_output=True, text=True, creationflags=CREATE_NO_WINDOW)
    if result.returncode != 0: 
        logger(f"[!] 编译失败:\n{result.stderr}\n{result.stdout}", "error")
        return False
    return True

class N8ProBuilder(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("N8PRO TF卡多功能音频播放生成工具 16/8/7BIT 44100HZ 硬件直通版")
        self.geometry("800x650")
        self.minsize(800, 550)
        self.configure(bg=WIN95_BG)
        self.tracks = []
        self.MAX_TRACKS = 254 
        self.MAX_DURATION_SEC = 5999
        self.setup_ui()
        self.check_dependencies()

    def setup_ui(self):
        self.option_add("*Font", ("SimSun", 9))
        self.option_add("*Background", WIN95_BG)
        top_frame = tk.Frame(self, bg=WIN95_BG, padx=10, pady=10)
        top_frame.pack(fill=tk.BOTH, expand=True)
        
        list_frame = tk.Frame(top_frame, bg=WIN95_BG)
        list_frame.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        tk.Label(list_frame, text=f"播放列表 (最多支持 {self.MAX_TRACKS} 个音频):", anchor="w").pack(fill=tk.X)
        
        list_box_frame = tk.Frame(list_frame, bd=2, relief=tk.SUNKEN, bg="white")
        list_box_frame.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        scrollbar = tk.Scrollbar(list_box_frame)
        scrollbar.pack(side=tk.RIGHT, fill=tk.Y)
        self.listbox = tk.Listbox(list_box_frame, yscrollcommand=scrollbar.set, bd=0, highlightthickness=0, selectmode=tk.EXTENDED, exportselection=False)
        self.listbox.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        scrollbar.config(command=self.listbox.yview)
        self.listbox.bind('<<ListboxSelect>>', self.on_track_select)
        
        btn_frame = tk.Frame(list_frame, bg=WIN95_BG, padx=5)
        btn_frame.pack(side=tk.LEFT, fill=tk.Y)
        self.btn_add = tk.Button(btn_frame, text="添加音频", relief=tk.RAISED, command=self.add_tracks)
        self.btn_add.pack(fill=tk.X, pady=(0, 2))
        self.btn_remove = tk.Button(btn_frame, text="移除选中", relief=tk.RAISED, command=self.remove_tracks)
        self.btn_remove.pack(fill=tk.X, pady=2)
        self.btn_up = tk.Button(btn_frame, text="向上移动", relief=tk.RAISED, command=lambda: self.move_track(-1))
        self.btn_up.pack(fill=tk.X, pady=2)
        self.btn_down = tk.Button(btn_frame, text="向下移动", relief=tk.RAISED, command=lambda: self.move_track(1))
        self.btn_down.pack(fill=tk.X, pady=2)
        self.btn_clear = tk.Button(btn_frame, text="清空列表", relief=tk.RAISED, command=self.clear_tracks)
        self.btn_clear.pack(fill=tk.X, pady=2)
        
        sep_frame = tk.Frame(btn_frame, height=2, bd=1, relief=tk.SUNKEN, bg=WIN95_BG)
        sep_frame.pack(fill=tk.X, pady=(15, 10))
        self.btn_save_proj = tk.Button(btn_frame, text="💾 保存工程", relief=tk.RAISED, command=self.save_project)
        self.btn_save_proj.pack(fill=tk.X, pady=2)
        self.btn_load_proj = tk.Button(btn_frame, text="📂 载入工程", relief=tk.RAISED, command=self.load_project)
        self.btn_load_proj.pack(fill=tk.X, pady=2)

        sep_ver = tk.Frame(btn_frame, height=2, bd=1, relief=tk.SUNKEN, bg=WIN95_BG)
        sep_ver.pack(fill=tk.X, pady=(12, 8))
        ver_frame = tk.LabelFrame(btn_frame, text=" 版本选择 ", relief=tk.GROOVE, bd=2, bg=WIN95_BG, padx=4, pady=4)
        ver_frame.pack(fill=tk.X)
        self.var_version = tk.StringVar(value="lyric")
        self.rb_lyric = tk.Radiobutton(ver_frame, text="动态歌词版", variable=self.var_version, value="lyric", bg=WIN95_BG, anchor="w", command=self.on_version_change)
        self.rb_lyric.pack(fill=tk.X)
        self.rb_nolyric = tk.Radiobutton(ver_frame, text="纯净无歌词", variable=self.var_version, value="nolyric", bg=WIN95_BG, anchor="w", command=self.on_version_change)
        self.rb_nolyric.pack(fill=tk.X)
        
        edit_frame = tk.LabelFrame(top_frame, text=" 曲目属性 (Properties) ", relief=tk.GROOVE, bd=2, bg=WIN95_BG, padx=10, pady=10)
        edit_frame.pack(side=tk.RIGHT, fill=tk.Y, padx=(10, 0))
        tk.Label(edit_frame, text="原始文件名:").pack(anchor="w")
        self.var_orig_name = tk.StringVar()
        tk.Entry(edit_frame, textvariable=self.var_orig_name, state="readonly", relief=tk.SUNKEN, bd=2, width=32).pack(fill=tk.X, pady=(0, 10))
        tk.Label(edit_frame, text="艺术家:").pack(anchor="w")
        self.var_artist = tk.StringVar()
        self.entry_artist = tk.Entry(edit_frame, textvariable=self.var_artist, relief=tk.SUNKEN, bd=2)
        self.entry_artist.pack(fill=tk.X)
        tk.Label(edit_frame, text="*(N8PRO极限界：10汉字或20字符)*", fg="red", font=("SimSun", 8)).pack(anchor="w", pady=(0, 10))
        tk.Label(edit_frame, text="歌曲名:").pack(anchor="w")
        self.var_title = tk.StringVar()
        self.entry_title = tk.Entry(edit_frame, textvariable=self.var_title, relief=tk.SUNKEN, bd=2)
        self.entry_title.pack(fill=tk.X)
        tk.Label(edit_frame, text="*(N8PRO极限界：10汉字或20字符)*", fg="red", font=("SimSun", 8)).pack(anchor="w", pady=(0, 15))
        
        self.vol_frame = tk.Frame(edit_frame, bg=WIN95_BG)
        self.vol_frame.pack(fill=tk.X, pady=(5, 5))
        self.lbl_vol = tk.Label(self.vol_frame, text="单曲音量增益倍率:", bg=WIN95_BG, font=("SimSun", 9, "bold"))
        self.lbl_vol.pack(anchor="w")
        self.var_track_gain = tk.DoubleVar(value=1.0)
        self.scale_gain = tk.Scale(self.vol_frame, variable=self.var_track_gain, from_=0.1, to=5.0, resolution=0.1, orient=tk.HORIZONTAL, bg=WIN95_BG)
        self.scale_gain.pack(fill=tk.X)
        self.btn_apply_all = tk.Button(self.vol_frame, text="[将此手动增益应用到所有曲目]", relief=tk.RAISED, command=self.apply_vol_to_all)
        self.btn_apply_all.pack(fill=tk.X, pady=(5, 0))
        self.btn_save = tk.Button(edit_frame, text="保存修改", relief=tk.RAISED, command=self.save_edit, height=2)
        self.btn_save.pack(fill=tk.X, pady=(15, 0))
        
        bottom_frame = tk.Frame(self, bg=WIN95_BG, padx=10)
        bottom_frame.pack(fill=tk.X, side=tk.BOTTOM, pady=(0, 10))
        sign_label = tk.Label(bottom_frame, text="MAKE BY YMLKING USE GEMINI (16/8/7BIT HARDWARE STREAM + 46ms LYRICS)", relief=tk.SUNKEN, bd=1, bg=WIN95_BG, fg="#555555", font=("Arial", 8, "bold"))
        sign_label.pack(side=tk.BOTTOM, fill=tk.X, pady=(5, 0))
        console_frame = tk.Frame(bottom_frame, bd=2, relief=tk.SUNKEN)
        console_frame.pack(side=tk.BOTTOM, fill=tk.BOTH, expand=True)
        self.console = scrolledtext.ScrolledText(console_frame, height=8, bg="black", fg="#00FF00", bd=0, font=("Consolas", 9))
        self.console.pack(fill=tk.BOTH, expand=True)
        self.console.tag_config("error", foreground="red")
        self.console.tag_config("warn", foreground="yellow")
        
        action_frame = tk.Frame(bottom_frame, bg=WIN95_BG)
        action_frame.pack(side=tk.BOTTOM, fill=tk.X, pady=(0, 5))

        left_action = tk.Frame(action_frame, bg=WIN95_BG)
        left_action.pack(side=tk.LEFT, fill=tk.Y)
        
        channel_frame = tk.Frame(left_action, bg=WIN95_BG)
        channel_frame.pack(anchor="w", pady=(0, 4))
        tk.Label(channel_frame, text="声道模式:", bg=WIN95_BG).pack(side=tk.LEFT)
        self.var_channel = tk.StringVar(value="复合单声道")
        self.combo_channel = ttk.Combobox(channel_frame, textvariable=self.var_channel, values=["复合单声道", "仅左声道", "仅右声道"], width=12, state="readonly")
        self.combo_channel.pack(side=tk.LEFT, padx=(5, 0))
        
        self.var_clean = tk.BooleanVar(value=True)
        self.chk_clean = tk.Checkbutton(left_action, text="压制后清理临时文件", variable=self.var_clean, bg=WIN95_BG)
        self.chk_clean.pack(anchor="w")
        
        self.var_normalize = tk.BooleanVar(value=False)
        self.chk_normalize = tk.Checkbutton(left_action, text="开启全局自动响度均衡 (LUFS)", variable=self.var_normalize, bg=WIN95_BG, command=self.on_normalize_toggle)
        self.chk_normalize.pack(anchor="w")
        
        self.global_lufs_frame = tk.Frame(action_frame, bg=WIN95_BG) 
        tk.Label(self.global_lufs_frame, text="专辑目标响度:", bg=WIN95_BG, fg="blue").pack(side=tk.LEFT, padx=(10, 0))
        self.var_global_lufs = tk.DoubleVar(value=-14.0) 
        self.scale_global_lufs = tk.Scale(self.global_lufs_frame, variable=self.var_global_lufs, from_=-24.0, to=-5.0, resolution=0.5, orient=tk.HORIZONTAL, bg=WIN95_BG, length=150, showvalue=1, command=lambda _: self.refresh_list())
        self.scale_global_lufs.pack(side=tk.LEFT)

        self.btn_build = tk.Button(action_frame, text="烧 录 N8PRO 母 带 ROM (16BIT)", font=("SimSun", 10, "bold"), relief=tk.RAISED, bd=3, command=self.start_build)
        self.btn_build.pack(side=tk.RIGHT, ipadx=20, ipady=5)
        
        self.lbl_lock_hint = tk.Label(self.vol_frame, text="", fg="red", bg=WIN95_BG, font=("SimSun", 8))
        self.lbl_lock_hint.pack(anchor="w")
        
    def log(self, msg, tag=None):
        def _update_ui():
            self.console.insert(tk.END, msg + "\n", tag)
            self.console.see(tk.END)
            self.update_idletasks()
        self.after(0, _update_ui)

    def check_dependencies(self):
        if not os.path.exists(FFMPEG_CMD):
            self.log("[!] 致命错误: 找不到 FFmpeg！请放在 src 目录下。", "error")
            self.btn_build.config(state=tk.DISABLED)
        if not os.path.exists(ASM6F_CMD):
            self.log("[!] 致命错误: 找不到 asm6f！请放在 src 目录下。", "error")
            self.btn_build.config(state=tk.DISABLED)
        if not os.path.exists(FONT_FILE):
            self.log("[!] 致命错误: 找不到字库文件 font.otf！请放在 src 目录下。", "error")
            self.btn_build.config(state=tk.DISABLED)
        if not os.path.exists(os.path.join(SRC_DIR, "Album.rbf")):
            self.log("[!] 警告: src 目录下未找到 Album.rbf，打包时将跳过复制该硬件固件。", "warn")

    def is_lyric_mode(self):
        return self.var_version.get() == "lyric"

    def on_version_change(self):
        if self.is_lyric_mode():
            self.log("[*] 已切换至：动态歌词版 (启用 46.44ms 硬件歌词，输出 Album.rbf)")
        else:
            self.log("[*] 已切换至：纯净无歌词版 (上半区居中 / 512KB-1MB 精简 CHR，输出 Album.rbf)")
        self.refresh_list()

    def on_normalize_toggle(self):
        if self.var_normalize.get():
            self.global_lufs_frame.pack(side=tk.LEFT, padx=(15, 0)) 
            self.scale_gain.config(state=tk.DISABLED)
            self.btn_apply_all.config(state=tk.DISABLED)
            self.lbl_lock_hint.config(text="*(已开启均衡，单曲增益锁定)*")
        else:
            self.global_lufs_frame.pack_forget() 
            self.scale_gain.config(state=tk.NORMAL)
            self.btn_apply_all.config(state=tk.NORMAL)
            self.lbl_lock_hint.config(text="")
            
        self.refresh_list()

    def format_time(self, seconds):
        if seconds >= 3600:
            h = seconds // 3600; m = (seconds % 3600) // 60; s = seconds % 60
            return f"{h:02d}:{m:02d}:{s:02d}"
        else:
            m = seconds // 60; s = seconds % 60
            return f"{m:02d}:{s:02d}"

    def get_fast_audio_duration(self, filepath):
        ext = os.path.splitext(filepath)[1].lower()
        if ext == '.wav':
            try:
                with wave.open(filepath, 'rb') as wf:
                    rate = wf.getframerate()
                    if rate > 0:
                        return int(wf.getnframes() // rate)
            except Exception:
                return None
        elif ext == '.flac':
            try:
                with open(filepath, 'rb') as f:
                    if f.read(4) != b'fLaC':
                        return None
                    while True:
                        hdr = f.read(4)
                        if len(hdr) < 4:
                            break
                        is_last = (hdr[0] & 0x80) != 0
                        btype = hdr[0] & 0x7F
                        blen = (hdr[1] << 16) | (hdr[2] << 8) | hdr[3]
                        if btype == 0 and blen >= 34:
                            data = f.read(34)
                            if len(data) == 34:
                                val = int.from_bytes(data[10:18], 'big')
                                sample_rate = (val >> 44) & 0xFFFFF
                                total_samples = val & 0xFFFFFFFFF
                                if sample_rate > 0 and total_samples > 0:
                                    return int(total_samples // sample_rate)
                            break
                        f.seek(blen, 1)
                        if is_last:
                            break
            except Exception:
                return None
        return None

    def get_audio_duration(self, filepath):
        fast = self.get_fast_audio_duration(filepath)
        if fast is not None:
            return fast
        try:
            cmd = [FFMPEG_CMD, '-hide_banner', '-i', filepath]
            process = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=CREATE_NO_WINDOW)
            _, err = process.communicate(timeout=10)
            output = err.decode('utf-8', errors='ignore')
            match = re.search(r"Duration:\s*(\d+):(\d{2}):(\d{2})", output)
            if match:
                return int(match.group(1)) * 3600 + int(match.group(2)) * 60 + int(match.group(3))
        except Exception:
            pass
        return 0

    def get_audio_durations_batch(self, filepaths):
        results = {}
        chunk_size = 25
        for start in range(0, len(filepaths), chunk_size):
            batch = filepaths[start:start + chunk_size]
            cmd = [FFMPEG_CMD, '-hide_banner']
            for p in batch:
                cmd.extend(['-i', p])
            try:
                proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=CREATE_NO_WINDOW)
                _, err = proc.communicate(timeout=30)
                output = err.decode('utf-8', errors='ignore')
                for part in re.split(r'(?=Input #\d+,)', output):
                    m_idx = re.match(r'Input #(\d+),', part)
                    if not m_idx:
                        continue
                    idx = int(m_idx.group(1))
                    if 0 <= idx < len(batch):
                        m_dur = re.search(r"Duration:\s*(\d+):(\d{2}):(\d{2})", part)
                        if m_dur:
                            results[batch[idx]] = int(m_dur.group(1)) * 3600 + int(m_dur.group(2)) * 60 + int(m_dur.group(3))
            except Exception:
                pass
            for p in batch:
                if p not in results:
                    results[p] = self.get_audio_duration(p)
        return results

    def save_project(self):
        if not self.tracks: return
        filepath = filedialog.asksaveasfilename(title="保存 N8PRO 工程", defaultextension=".json", filetypes=[("JSON 工程文件", "*.json")])
        if filepath:
            try:
                with open(filepath, 'w', encoding='utf-8') as f: json.dump(self.tracks, f, ensure_ascii=False, indent=2)
                self.log(f"[*] 工程已成功保存至: {filepath}")
            except Exception as e: self.log(f"[!] 保存工程失败: {e}", "error")

    def load_project(self):
        filepath = filedialog.askopenfilename(title="载入 N8PRO 工程", filetypes=[("JSON 工程文件", "*.json")])
        if filepath:
            try:
                with open(filepath, 'r', encoding='utf-8') as f: data = json.load(f)
                valid_tracks = []; missing_count = 0
                for t in data:
                    if os.path.exists(t.get('path', '')):
                        t['has_lrc'] = bool(find_lrc_path(t['path']))
                        valid_tracks.append(t)
                    else:
                        missing_count += 1
                        self.log(f"[!] 探针警告: 源文件丢失 -> {t.get('path')}", "warn")
                self.tracks = valid_tracks[:self.MAX_TRACKS]
                self.refresh_list()
                self.log(f"[*] 工程载入成功！恢复了 {len(self.tracks)} 首曲目。")
                if self.is_lyric_mode():
                    lrc_logs, trunc_cnt, coll_cnt = collect_lrc_issues(self.tracks, start_idx=1)
                    for msg, tag in lrc_logs:
                        self.log(msg, tag)
                    if trunc_cnt > 0:
                        self.log(f"[!] 共检测到 {trunc_cnt} 句歌词超过 15 汉字宽度上限将被截断，请检查上方红字记录。", "error")
                    if coll_cnt > 0:
                        self.log(f"[!] 共检测到 {coll_cnt} 句歌词因相邻间隔 < 0.05s 发生时间格冲突被覆盖，请检查上方黄字记录。", "warn")
                if missing_count > 0: messagebox.showwarning("源文件丢失", f"有 {missing_count} 首曲目的原文件丢失已被剔除！")
                self.btn_add.config(state=tk.NORMAL if len(self.tracks) < self.MAX_TRACKS else tk.DISABLED)
            except Exception as e: self.log(f"[!] 读取工程失败: {e}", "error")

    def add_tracks(self):
        files = filedialog.askopenfilenames(title="选择音频文件", filetypes=[("音频", "*.mp3 *.wav *.flac *.m4a *.ogg")])
        if not files:
            return
        if len(self.tracks) + len(files) > self.MAX_TRACKS:
            messagebox.showwarning("容量警告", f"极限为 {self.MAX_TRACKS} 首曲目，多余的音轨已被自动丢弃！")
            files = files[:self.MAX_TRACKS - len(self.tracks)]
        self.set_ui_state(tk.DISABLED)
        threading.Thread(target=self._add_tracks_worker, args=(list(files),), daemon=True).start()

    def _add_tracks_worker(self, files):
        try:
            self.log(f"[+] 正在极速扫描 {len(files)} 个音频文件...")
            norm_files = [os.path.normpath(f) for f in files]
            durations = {}
            need_ffmpeg = []

            for nf in norm_files:
                d = self.get_fast_audio_duration(nf)
                if d is not None:
                    durations[nf] = d
                else:
                    need_ffmpeg.append(nf)

            if need_ffmpeg:
                durations.update(self.get_audio_durations_batch(need_ffmpeg))

            new_tracks = []
            for norm_f in norm_files:
                orig_name = os.path.splitext(os.path.basename(norm_f))[0]
                dur = durations.get(norm_f, 0)

                if dur >= self.MAX_DURATION_SEC:
                    self.log(f"[拦截] 《{orig_name}》时长超限，拒绝加载！", "error")
                    continue

                norm_title_str = normalize_mixed_text(orig_name)
                if ' - ' in norm_title_str:
                    parts = norm_title_str.split(' - ', 1)
                    artist, title = parts[0].strip(), parts[1].strip()
                elif '-' in norm_title_str:
                    parts = norm_title_str.split('-', 1)
                    artist, title = parts[0].strip(), parts[1].strip()
                else:
                    artist, title = "未知艺术家", norm_title_str.strip()

                new_tracks.append({
                    'path': norm_f,
                    'orig_name': orig_name,
                    'artist': artist[:20],
                    'title': title[:20],
                    'duration': dur,
                    'gain': 1.0,
                    'show_vol': False,
                    'has_lrc': bool(find_lrc_path(norm_f))
                })

            start_idx = len(self.tracks) + 1
            lrc_logs, trunc_cnt, coll_cnt = collect_lrc_issues(new_tracks, start_idx=start_idx)
            self.after(0, lambda: self._finish_add_tracks(new_tracks, lrc_logs, trunc_cnt, coll_cnt))
        except Exception as e:
            self.log(f"[!] 导入异常: {e}", "error")
            self.after(0, lambda: self.set_ui_state(tk.NORMAL))

    def _finish_add_tracks(self, new_tracks, lrc_logs, trunc_cnt, coll_cnt):
        self.tracks.extend(new_tracks)
        self.set_ui_state(tk.NORMAL)
        self.refresh_list()
        self.log(f"[OK] 导入完成，共新增 {len(new_tracks)} 首曲目。")
        if self.is_lyric_mode():
            for msg, tag in lrc_logs:
                self.log(msg, tag)
            if trunc_cnt > 0:
                self.log(f"[!] 共检测到 {trunc_cnt} 句歌词超过 15 汉字宽度上限将被截断，请检查上方红字记录。", "error")
            if coll_cnt > 0:
                self.log(f"[!] 共检测到 {coll_cnt} 句歌词因相邻间隔 < 0.05s 发生时间格冲突被覆盖，请检查上方黄字记录。", "warn")

    def refresh_list(self):
        self.listbox.delete(0, tk.END)
        is_lufs_mode = self.var_normalize.get()
        global_lufs_val = self.var_global_lufs.get()
        
        for i, t in enumerate(self.tracks):
            time_str = self.format_time(t['duration'])
            base_text = f"{i+1:03d}. [{time_str}] {t['artist']} - {t['title']}" if len(self.tracks)>99 else f"{i+1:02d}. [{time_str}] {t['artist']} - {t['title']}"
            
            if is_lufs_mode:
                base_text += f" [全局响度: {global_lufs_val} LUFS]"
            elif t.get('show_vol', False):
                base_text += f" [单曲增益: {t.get('gain', 1.0)}x]"

            if self.is_lyric_mode() and t.get('has_lrc', False):
                base_text += " [LRC]"
                
            self.listbox.insert(tk.END, base_text)

    def on_track_select(self, event):
        sel = self.listbox.curselection()
        if len(sel) == 1:
            idx = sel[0]
            t = self.tracks[idx]
            self.var_orig_name.set(t['orig_name'])
            self.var_artist.set(t['artist'])
            self.var_title.set(t['title'])
            self.var_track_gain.set(t.get('gain', 1.0))

    def apply_vol_to_all(self):
        if not self.tracks: return
        gain_val = self.var_track_gain.get()
        for t in self.tracks:
            t['gain'] = gain_val
            t['show_vol'] = True 
        self.log(f"[*] 批量同步完成 (单曲手动 Gain: {gain_val}x)")
        self.refresh_list()

    def save_edit(self):
        sel = self.listbox.curselection()
        if len(sel) == 1:
            idx = sel[0]
            self.tracks[idx]['artist'] = normalize_mixed_text(self.var_artist.get().strip())[:20]
            self.tracks[idx]['title'] = normalize_mixed_text(self.var_title.get().strip())[:20]
            self.tracks[idx]['gain'] = self.var_track_gain.get()
            self.tracks[idx]['show_vol'] = True 
            self.refresh_list()
            self.listbox.selection_set(idx)
            self.listbox.see(idx)
            self.log(f"[*] 曲目 {idx+1:03d} 元数据已单独更新。")

    def remove_tracks(self):
        sel = self.listbox.curselection()
        if sel:
            min_idx = min(sel)
            for idx in sorted(sel, reverse=True): self.tracks.pop(idx)
            self.btn_add.config(state=tk.NORMAL)
            self.refresh_list()
            if self.tracks:
                new_sel = min(min_idx, len(self.tracks) - 1)
                self.listbox.selection_set(new_sel)
                self.listbox.activate(new_sel)
                self.listbox.see(new_sel)
                self.on_track_select(None) 
            else:
                self.var_orig_name.set(""); self.var_artist.set(""); self.var_title.set("")
            self.listbox.focus_set()

    def move_track(self, direction):
        sel = self.listbox.curselection()
        if not sel: return
        indices, new_sel = list(sel), []
        
        if direction == -1:
            indices.sort()
            for idx in indices:
                if idx > 0 and (idx - 1) not in indices:
                    self.tracks[idx], self.tracks[idx - 1] = self.tracks[idx - 1], self.tracks[idx]
                    new_sel.append(idx - 1)
                else: new_sel.append(idx)
        elif direction == 1:
            indices.sort(reverse=True)
            for idx in indices:
                if idx < len(self.tracks) - 1 and (idx + 1) not in indices:
                    self.tracks[idx], self.tracks[idx + 1] = self.tracks[idx + 1], self.tracks[idx]
                    new_sel.append(idx + 1)
                else: new_sel.append(idx)
                
        self.refresh_list()
        
        for idx in new_sel: 
            self.listbox.selection_set(idx)
            
        if new_sel:
            if direction == -1:
                self.listbox.see(new_sel[0])  
            else:
                self.listbox.see(new_sel[-1]) 

    def clear_tracks(self):
        self.tracks.clear()
        self.btn_add.config(state=tk.NORMAL)
        self.refresh_list()

    def set_ui_state(self, state):
        buttons = [
            self.btn_add, self.btn_remove, self.btn_up, self.btn_down, self.btn_clear, 
            self.btn_save, self.btn_build, self.btn_apply_all, self.btn_save_proj, self.btn_load_proj
        ]
        for btn in buttons:
            btn.config(state=state)

        self.entry_artist.config(state=state)
        self.entry_title.config(state=state)
        self.listbox.config(state=state)
        
        self.chk_clean.config(state=state)
        self.chk_normalize.config(state=state)
        self.rb_lyric.config(state=state)
        self.rb_nolyric.config(state=state)

        combo_state = "readonly" if state == tk.NORMAL else "disabled"
        self.combo_channel.config(state=combo_state)

        if state == tk.DISABLED:
            self.scale_gain.config(state=tk.DISABLED)
            self.scale_global_lufs.config(state=tk.DISABLED)
        else:
            if self.var_normalize.get():
                self.scale_gain.config(state=tk.DISABLED) 
                self.scale_global_lufs.config(state=tk.NORMAL)
            else:
                self.scale_gain.config(state=tk.NORMAL)
                self.scale_global_lufs.config(state=tk.NORMAL)

        if state == tk.NORMAL and len(self.tracks) >= self.MAX_TRACKS: 
            self.btn_add.config(state=tk.DISABLED)

    def start_build(self):
        if not self.tracks:
            messagebox.showinfo("提示", "播放列表为空！")
            return
        self.set_ui_state(tk.DISABLED)
        self.console.delete(1.0, tk.END)
        threading.Thread(target=self.build_process, daemon=True).start()

    def build_process(self):
        try:
            lyric_mode = self.is_lyric_mode()
            if not core_preflight_check(self.tracks, lyric_mode, self.log): return

            self.log("[+] 正在清理输出目录并准备转码...")
            if not os.path.exists(OUT_DIR): os.makedirs(OUT_DIR)
            else:
                for filename in os.listdir(OUT_DIR):
                    fp = os.path.join(OUT_DIR, filename)
                    if os.path.isfile(fp): 
                        try: os.unlink(fp)
                        except: pass

            core_process_audio(self.tracks, self.var_normalize.get(), self.var_global_lufs.get(), self.var_channel.get(), self.log)
            for idx, t in enumerate(self.tracks):
                if t.get("file_size", 0) <= 0:
                    self.log(f"[!] 压制中止: 曲目 {idx+1:03d}《{t.get('orig_name', '')}》音频转换失败 (0 字节)，请检查源文件是否损坏！", "error")
                    return
            if not core_build_rom_data(self.tracks, lyric_mode, self.log): return
            if not core_compile_rom(self.log): return

            self.log("[+] 转移文件至 N8PRO_Album 目录...")
            is_255 = len(self.tracks) > 99
            
            try:
                target_nes = os.path.join(OUT_DIR, "Album.nes")
                if os.path.exists(target_nes): os.remove(target_nes) 
                shutil.move(os.path.join(SRC_DIR, "Album.nes"), target_nes)
                for i in range(len(self.tracks)):
                    pcm_name = f"TRK{i+1:03d}.PCM" if is_255 else f"TRACK{i+1:02d}.PCM"
                    src_pcm = os.path.join(SRC_DIR, pcm_name)
                    if os.path.exists(src_pcm): shutil.move(src_pcm, os.path.join(OUT_DIR, pcm_name))
                
                # 16/8/7-Bit 硬件直通架构无论是否带歌词均需 Album.rbf
                src_rbf = os.path.join(SRC_DIR, "Album.rbf")
                target_rbf = os.path.join(OUT_DIR, "Album.rbf")
                if os.path.exists(src_rbf):
                    shutil.copy2(src_rbf, target_rbf)
                    self.log("[+] 已同步复制硬件固件 Album.rbf 至 N8PRO_Album 目录。")
                else:
                    self.log("[!] 未找到 src/Album.rbf，跳过复制固件文件。", "warn")
            except PermissionError:
                self.log("[!] 严重警告: Album.nes 或 Album.rbf 被占用！请关闭模拟器后手动将 src 目录下的文件移出。", "error")
                return
            except Exception as e: 
                self.log(f"[!] 文件错误: {e}", "error")
                return
            
            if self.var_clean.get():
                temp_files = ["chrrom.chr", "lyric_banks.bin", "ui_nametable.bin", "ui_numbers.inc", "track_meta.inc", "build_config.inc"]
                for f in temp_files:
                    fp = os.path.join(SRC_DIR, f)
                    if os.path.exists(fp):
                        try: os.unlink(fp)
                        except: pass
            mode_done = "动态歌词版" if lyric_mode else "纯净无歌词版"
            self.log(f"\n[OK] 16/8/7BIT 硬件直通母带 ({mode_done}) 打包完毕！")
        except Exception as e: self.log(f"[!] 异常: {e}", "error")
        finally: self.after(0, lambda: self.set_ui_state(tk.NORMAL))

if __name__ == "__main__":
    app = N8ProBuilder()
    app.mainloop()
