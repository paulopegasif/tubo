#!/usr/bin/env python3
# -*- coding: utf-8 -*-

"""
╔═══════════════════════════════════════════════════════════════════╗
║                           🎬 TUBO CLI 🎵                          ║
║  Downloads em alta performance com suporte a Vídeo, Áudio e Mais  ║
╚═══════════════════════════════════════════════════════════════════╝
"""

import os
import sys
import time
import shutil
import subprocess
from pathlib import Path

# Diretório base: SEMPRE a pasta onde o script está localizado
BASE_DIR = Path(__file__).resolve().parent
VENV_DIR = BASE_DIR / ".venv"
VENV_PYTHON = VENV_DIR / "bin" / "python"

if VENV_PYTHON.exists() and Path(sys.prefix).resolve() != VENV_DIR.resolve():
    os.execv(str(VENV_PYTHON), [str(VENV_PYTHON), *sys.argv])


def _ensure_dependencies():
    """Garante que 'rich' e 'yt-dlp' estejam disponíveis, usando .venv se necessário."""
    missing = []
    for module_name, pip_name in [("rich", "rich"), ("yt_dlp", "yt-dlp")]:
        try:
            __import__(module_name)
        except ImportError:
            missing.append(pip_name)

    if not missing:
        return

    print(f"Instalando dependências ({', '.join(missing)})...")
    if sys.prefix == sys.base_prefix:
        if not VENV_PYTHON.exists():
            subprocess.check_call([sys.executable, "-m", "venv", str(VENV_DIR)])
        subprocess.check_call([str(VENV_PYTHON), "-m", "pip", "install", "-U", *missing])
        os.execv(str(VENV_PYTHON), [str(VENV_PYTHON), *sys.argv])

    subprocess.check_call([sys.executable, "-m", "pip", "install", "-U", *missing])


_ensure_dependencies()

from rich.console import Console
from rich.markup import escape
from rich.panel import Panel
from rich.table import Table
from rich.prompt import Prompt
from rich.text import Text
from rich.progress import (
    Progress,
    SpinnerColumn,
    TextColumn,
    BarColumn,
    TaskProgressColumn,
    DownloadColumn,
    TransferSpeedColumn,
    TimeRemainingColumn,
)
import yt_dlp

# Localização do FFmpeg
FFMPEG_PATH = shutil.which("ffmpeg")
if not FFMPEG_PATH:
    for candidate in [
        "/opt/homebrew/bin/ffmpeg",
        "/usr/local/bin/ffmpeg",
        "/usr/bin/ffmpeg",
    ]:
        if os.path.exists(candidate):
            FFMPEG_PATH = candidate
            break

# Localização de runtime JavaScript (Deno / Node) para resolver desafios do YouTube
DENO_PATH = shutil.which("deno") or ("/opt/homebrew/bin/deno" if os.path.exists("/opt/homebrew/bin/deno") else None)
NODE_PATH = shutil.which("node")

# Arquivo opcional de cookies
COOKIE_FILE = BASE_DIR / "cookies.txt"

console = Console()


def get_ytdlp_version():
    """Retorna a versão instalada do yt-dlp."""
    try:
        from yt_dlp.version import __version__
        return __version__
    except Exception:
        return "Ativo"


def format_duration(seconds):
    """Converte segundos em formato hh:mm:ss ou mm:ss."""
    if not seconds:
        return "Indisponível"
    seconds = int(seconds)
    hours = seconds // 3600
    minutes = (seconds % 3600) // 60
    secs = seconds % 60
    if hours > 0:
        return f"{hours:02d}:{minutes:02d}:{secs:02d}"
    return f"{minutes:02d}:{secs:02d}"


def format_number(num):
    """Formata visualizações de forma amigável (ex: 1.2M, 450K)."""
    if not num:
        return "0"
    num = int(num)
    if num >= 1_000_000:
        return f"{num / 1_000_000:.1f}M"
    if num >= 1_000:
        return f"{num / 1_000:.1f}K"
    return str(num)


def format_bytes(bytes_val):
    """Converte bytes em formato legível (KB, MB, GB)."""
    if not bytes_val or bytes_val <= 0:
        return "0 B"
    for unit in ["B", "KB", "MB", "GB", "TB"]:
        if bytes_val < 1024.0:
            return f"{bytes_val:.1f} {unit}"
        bytes_val /= 1024.0
    return f"{bytes_val:.1f} PB"


def display_banner(selected_browser_cookie=None):
    """Exibe o cabeçalho estilizado do aplicativo com status dos componentes."""
    console.clear()
    
    header_text = Text()
    header_text.append("▶  TUBO CLI  ◀\n", style="bold red")
    header_text.append("Baixe vídeos e áudios com a máxima velocidade e qualidade\n\n", style="bright_white")
    
    header_text.append("📁 Salvar em: ", style="bold yellow")
    header_text.append(f"{BASE_DIR}\n", style="bold cyan underline")
    
    header_text.append("📦 yt-dlp: ", style="bold green")
    header_text.append(f"v{get_ytdlp_version()}  ", style="dim green")
    
    if DENO_PATH:
        header_text.append("⚡ JS Solver: ", style="bold green")
        header_text.append("Deno (Anti-403 Ativo)  ", style="green")
    elif NODE_PATH:
        header_text.append("⚡ JS Solver: ", style="bold green")
        header_text.append("Node.js (Ativo)  ", style="green")

    if FFMPEG_PATH:
        header_text.append("⚙️ FFmpeg: ", style="bold green")
        header_text.append("Ativo\n", style="dim green")
    else:
        header_text.append("⚠️ FFmpeg: ", style="bold yellow")
        header_text.append("Não detectado\n", style="yellow")

    if selected_browser_cookie:
        header_text.append(f"🍪 Cookies: Autenticado via {selected_browser_cookie.title()}\n", style="bold magenta")
    elif COOKIE_FILE.exists():
        header_text.append("🍪 Cookies: Arquivo cookies.txt carregado\n", style="bold green")

    panel = Panel(
        header_text,
        border_style="bold red",
        subtitle="[bold white]v2.1[/bold white] • [dim]Pressione [bold red]Ctrl+C[/bold red] para cancelar[/dim]",
        padding=(1, 2)
    )
    console.print(panel)


class RichDownloadHook:
    """Gerencia a barra de progresso visual com suporte a múltiplos fluxos e FFmpeg."""

    def __init__(self, progress_instance):
        self.progress = progress_instance
        self.task_id = None
        self.current_filename = None
        self.downloaded_files = []

    def progress_hook(self, d):
        status = d.get("status")
        
        if status == "downloading":
            fname = d.get("filename", "")
            downloaded = d.get("downloaded_bytes", 0)
            total = d.get("total_bytes") or d.get("total_bytes_estimate")

            # Detecta se trocou de fluxo (ex: de vídeo para áudio)
            if fname != self.current_filename:
                self.current_filename = fname
                base = os.path.basename(fname)

                # Identifica tipo de fluxo
                if any(x in base for x in [".f395", ".f396", ".f397", ".f398", ".f399", ".f137", ".f136", ".f248", ".f303"]):
                    stream_desc = "🎬 Baixando fluxo de vídeo"
                elif any(x in base for x in [".f140", ".f251", ".f250", ".f249", ".f139"]):
                    stream_desc = "🎵 Baixando fluxo de áudio"
                elif "audio" in base.lower():
                    stream_desc = "🎵 Baixando áudio"
                elif "video" in base.lower():
                    stream_desc = "🎬 Baixando vídeo"
                else:
                    stream_desc = "📥 Baixando arquivo"

                if self.task_id is not None:
                    self.progress.remove_task(self.task_id)

                self.task_id = self.progress.add_task(
                    f"[bold cyan]{stream_desc}",
                    total=total if total and total > 0 else None,
                    completed=downloaded
                )
            else:
                if self.task_id is not None:
                    self.progress.update(
                        self.task_id,
                        completed=downloaded,
                        total=total if total and total > 0 else None
                    )

        elif status == "finished":
            fname = d.get("filename")
            if fname and fname not in self.downloaded_files:
                self.downloaded_files.append(fname)
            if self.task_id is not None:
                total = d.get("total_bytes") or d.get("downloaded_bytes")
                if total:
                    self.progress.update(self.task_id, completed=total, total=total)

    def postprocessor_hook(self, d):
        status = d.get("status")
        pp = d.get("postprocessor")

        if status == "started":
            msg = "⚙️ Processando arquivo..."
            if pp == "Merger":
                msg = "⚙️ Mesclando vídeo e áudio com FFmpeg..."
            elif pp == "FFmpegExtractAudio":
                msg = "⚙️ Extraindo e convertendo áudio com FFmpeg..."
            elif pp == "MoveFiles":
                msg = "📁 Organizando arquivo final..."

            if self.task_id is not None:
                self.progress.update(self.task_id, description=f"[bold yellow]{msg}")

        elif status == "finished":
            if pp in ("Merger", "FFmpegExtractAudio", "MoveFiles"):
                if self.task_id is not None:
                    self.progress.update(self.task_id, description="[bold green]✅ Processamento concluído!")


def build_options(format_choice, quality_choice=None, is_playlist=False, browser_cookie=None):
    """Constrói o dicionário de opções do yt-dlp otimizado para evitar HTTP 403."""
    opts = {
        # Diretório de destino: SEMPRE na pasta do script
        "paths": {
            "home": str(BASE_DIR),
        },
        "outtmpl": "%(title)s.%(ext)s",
        "noplaylist": not is_playlist,
        "ignoreerrors": False,
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        # Parâmetros vitais anti-403: resolve os desafios de JavaScript do YouTube (EJS) via Deno/Node
        "remote_components": ["ejs:github"],
        "retries": 10,
        "fragment_retries": 10,
        "socket_timeout": 30,
        "windowsfilenames": True,
    }

    # Gerenciamento de cookies (evita bloqueios de IP e verificações de bot)
    if browser_cookie:
        opts["cookiesfrombrowser"] = (browser_cookie,)
    elif COOKIE_FILE.exists():
        opts["cookiefile"] = str(COOKIE_FILE)

    if FFMPEG_PATH:
        opts["ffmpeg_location"] = FFMPEG_PATH

    # Seleção de formato
    if format_choice == "1":  # Vídeo MP4
        # Prioriza codecs universais compatíveis com macOS/QuickTime (H.264 e AAC)
        opts["format_sort"] = ["res", "ext:mp4:m4a", "vcodec:h264", "acodec:m4a"]
        opts["merge_output_format"] = "mp4"

        if quality_choice == "1":
            # Máxima qualidade disponível (4K, 2K, 1080p, 60fps)
            opts["format"] = "bestvideo+bestaudio/best"
        elif quality_choice == "2":
            # 1080p Full HD
            opts["format"] = "bestvideo[height<=1080]+bestaudio/best[height<=1080]/best"
        elif quality_choice == "3":
            # 720p HD
            opts["format"] = "bestvideo[height<=720]+bestaudio/best[height<=720]/best"
        elif quality_choice == "4":
            # 480p SD
            opts["format"] = "bestvideo[height<=480]+bestaudio/best[height<=480]/best"
        else:
            opts["format"] = "bestvideo+bestaudio/best"

    elif format_choice == "2":  # Áudio MP3 (320 kbps)
        opts["format"] = "bestaudio/best"
        opts["postprocessors"] = [{
            "key": "FFmpegExtractAudio",
            "preferredcodec": "mp3",
            "preferredquality": "320",
        }]

    elif format_choice == "3":  # Áudio MP3 (192 kbps)
        opts["format"] = "bestaudio/best"
        opts["postprocessors"] = [{
            "key": "FFmpegExtractAudio",
            "preferredcodec": "mp3",
            "preferredquality": "192",
        }]

    elif format_choice == "4":  # Áudio M4A / AAC
        opts["format"] = "bestaudio[ext=m4a]/bestaudio/best"
        opts["postprocessors"] = [{
            "key": "FFmpegExtractAudio",
            "preferredcodec": "m4a",
        }]

    elif format_choice == "5":  # Áudio WAV (Lossless)
        opts["format"] = "bestaudio/best"
        opts["postprocessors"] = [{
            "key": "FFmpegExtractAudio",
            "preferredcodec": "wav",
        }]

    return opts


def fetch_video_info(url, browser_cookie=None):
    """Obtém os metadados do vídeo ou playlist com indicador visual."""
    extract_opts = {
        "quiet": True,
        "no_warnings": True,
        "extract_flat": "in_playlist",
        "socket_timeout": 20,
        "remote_components": ["ejs:github"],
    }
    if browser_cookie:
        extract_opts["cookiesfrombrowser"] = (browser_cookie,)
    elif COOKIE_FILE.exists():
        extract_opts["cookiefile"] = str(COOKIE_FILE)

    with yt_dlp.YoutubeDL(extract_opts) as ydl:
        return ydl.extract_info(url, download=False)


def display_info_card(info):
    """Exibe um painel elegante com as informações do vídeo ou playlist."""
    is_playlist = "entries" in info and bool(info.get("entries"))

    table = Table(show_header=False, box=None, padding=(0, 1))
    table.add_column("Chave", style="bold cyan", width=16)
    table.add_column("Valor", style="bright_white")

    if is_playlist:
        entries = list(info.get("entries", []))
        total_items = len(entries)
        title = info.get("title") or "Playlist sem título"
        uploader = info.get("uploader") or info.get("channel") or "Desconhecido"
        
        table.add_row("📌 Playlist:", f"[bold yellow]{escape(title)}[/bold yellow]")
        table.add_row("👤 Canal/Autor:", escape(uploader))
        table.add_row("🔢 Total de vídeos:", f"[bold green]{total_items} vídeos[/bold green]")
        
        # Mostra os 3 primeiros vídeos de exemplo
        preview_titles = [e.get("title") for e in entries[:3] if e and e.get("title")]
        if preview_titles:
            preview_str = ", ".join(preview_titles)
            if total_items > 3:
                preview_str += f" e mais {total_items - 3}..."
            table.add_row("👀 Exemplo:", f"[dim]{escape(preview_str)}[/dim]")

        panel = Panel(
            table,
            title="[bold yellow]📋 Informações da Playlist[/bold yellow]",
            border_style="yellow",
            padding=(1, 2)
        )
    else:
        title = info.get("title") or "Vídeo do YouTube"
        uploader = info.get("uploader") or info.get("channel") or "Desconhecido"
        duration = format_duration(info.get("duration"))
        views = format_number(info.get("view_count"))

        table.add_row("📌 Título:", f"[bold white]{escape(title)}[/bold white]")
        table.add_row("👤 Canal:", escape(uploader))
        table.add_row("⏱️ Duração:", f"[bold cyan]{duration}[/bold cyan]")
        table.add_row("👁️ Visualizações:", f"[green]{views}[/green]")

        panel = Panel(
            table,
            title="[bold red]🎬 Informações do Vídeo[/bold red]",
            border_style="red",
            padding=(1, 2)
        )

    console.print(panel)
    return is_playlist


def choose_format_and_quality():
    """Apresenta os menus organizados para seleção de formato e qualidade."""
    menu_table = Table(title="[bold yellow]⚡ Escolha o Formato e Qualidade[/bold yellow]", border_style="grey37", show_lines=True)
    menu_table.add_column("Opção", style="bold red", justify="center", width=8)
    menu_table.add_column("Tipo", style="bold cyan", width=12)
    menu_table.add_column("Descrição", style="bright_white")
    menu_table.add_column("Qualidade / Resolução", style="green")

    menu_table.add_row("[1]", "Vídeo (MP4)", "Melhor Qualidade Possível", "4K / 2K / 1080p 60fps")
    menu_table.add_row("[2]", "Vídeo (MP4)", "Full HD", "1080p")
    menu_table.add_row("[3]", "Vídeo (MP4)", "Alta Definição (HD)", "720p")
    menu_table.add_row("[4]", "Vídeo (MP4)", "Qualidade Rápida (SD)", "480p (Mais leve)")
    menu_table.add_row("[5]", "Áudio (MP3)", "Alta Fidelidade", "320 kbps (Melhor som)")
    menu_table.add_row("[6]", "Áudio (MP3)", "Qualidade Padrão", "192 kbps (Equilibrado)")
    menu_table.add_row("[7]", "Áudio (M4A)", "Áudio Original Apple/AAC", "Original (Ótimo p/ iPhone)")
    menu_table.add_row("[8]", "Áudio (WAV)", "Áudio Studio Lossless", "Sem Compressão")
    menu_table.add_row("[0]", "Cancelar", "Voltar para o menu principal", "-")

    console.print(menu_table)

    while True:
        choice = Prompt.ask("\n[bold yellow]👉 Digite sua opção[/bold yellow]", choices=["0", "1", "2", "3", "4", "5", "6", "7", "8"], default="1")
        
        if choice == "0":
            return None, None
        elif choice == "1":
            return "1", "1"
        elif choice == "2":
            return "1", "2"
        elif choice == "3":
            return "1", "3"
        elif choice == "4":
            return "1", "4"
        elif choice == "5":
            return "2", None
        elif choice == "6":
            return "3", None
        elif choice == "7":
            return "4", None
        elif choice == "8":
            return "5", None


def ensure_mp4_compatibility(file_path):
    """
    Garante que arquivos .mp4 usem codecs universais (H.264 para vídeo e AAC para áudio),
    tornando-os 100% compatíveis com macOS QuickTime, QuickLook, Finder, iPhone e Final Cut.
    """
    if not file_path or not os.path.exists(file_path):
        return file_path

    if not str(file_path).lower().endswith(".mp4"):
        return file_path

    if not FFMPEG_PATH:
        return file_path

    try:
        import json
        probe_cmd = [
            "ffprobe", "-v", "quiet",
            "-print_format", "json",
            "-show_streams",
            str(file_path)
        ]
        probe_output = subprocess.check_output(probe_cmd, stderr=subprocess.DEVNULL)
        probe_data = json.loads(probe_output.decode())

        video_codec = None
        audio_codec = None

        for stream in probe_data.get("streams", []):
            c_type = stream.get("codec_type")
            c_name = stream.get("codec_name", "").lower()
            if c_type == "video" and not video_codec:
                video_codec = c_name
            elif c_type == "audio" and not audio_codec:
                audio_codec = c_name

        needs_video_transcode = video_codec and video_codec not in ["h264", "avc1", "hevc", "h265"]
        needs_audio_transcode = audio_codec and audio_codec not in ["aac", "mp4a", "alac"]

        if not needs_video_transcode and not needs_audio_transcode:
            return file_path

        temp_fixed = str(file_path) + ".fixed.mp4"
        console.print("[bold yellow]⚙️ Ajustando codecs para compatibilidade com QuickTime/Mac (H.264 + AAC)...[/bold yellow]")

        ffmpeg_cmd = [FFMPEG_PATH, "-y", "-i", str(file_path)]

        if needs_video_transcode:
            ffmpeg_cmd.extend(["-c:v", "libx264", "-preset", "fast", "-crf", "22"])
        else:
            ffmpeg_cmd.extend(["-c:v", "copy"])

        if needs_audio_transcode:
            ffmpeg_cmd.extend(["-c:a", "aac", "-b:a", "192k"])
        else:
            ffmpeg_cmd.extend(["-c:a", "copy"])

        ffmpeg_cmd.append(temp_fixed)

        subprocess.run(ffmpeg_cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

        if os.path.exists(temp_fixed) and os.path.getsize(temp_fixed) > 0:
            os.replace(temp_fixed, file_path)

        return file_path

    except Exception:
        return file_path


def perform_download(url, opts, video_info):
    """Executa o download utilizando yt-dlp e renderiza a barra de carregamento Rich."""
    progress = Progress(
        SpinnerColumn(spinner_name="dots", style="bold red"),
        TextColumn("[bold bright_white]{task.description}"),
        BarColumn(bar_width=32, style="grey37", complete_style="bold red", finished_style="bold green"),
        TaskProgressColumn("[bold cyan]{task.percentage:>3.1f}%[/bold cyan]"),
        DownloadColumn(),
        TransferSpeedColumn(),
        TimeRemainingColumn(),
        console=console,
        transient=False,
    )

    hook_manager = RichDownloadHook(progress)
    opts["progress_hooks"] = [hook_manager.progress_hook]
    opts["postprocessor_hooks"] = [hook_manager.postprocessor_hook]

    console.print("\n[bold cyan]🚀 Iniciando transferência...[/bold cyan]\n")

    start_time = time.time()
    downloaded_path = None

    try:
        with progress:
            with yt_dlp.YoutubeDL(opts) as ydl:
                result_info = ydl.extract_info(url, download=True)
                
                # Obtém o caminho do arquivo baixado
                if result_info:
                    req_dl = result_info.get("requested_downloads")
                    if req_dl and len(req_dl) > 0 and req_dl[0].get("filepath"):
                        downloaded_path = req_dl[0].get("filepath")
                    else:
                        prep = ydl.prepare_filename(result_info)
                        if prep and os.path.exists(prep):
                            downloaded_path = prep

        elapsed = time.time() - start_time

        console.print()
        
        # Localiza o arquivo mais recente caso o caminho exato não tenha sido capturado
        if not downloaded_path or not os.path.exists(downloaded_path):
            candidates = sorted(BASE_DIR.glob("*"), key=os.path.getmtime, reverse=True)
            for c in candidates:
                # Só vale um arquivo criado por este download, nunca outro que já estava na pasta.
                if c.is_file() and c.stat().st_mtime >= start_time and c.name != "downloader.py" and not c.name.endswith(".part"):
                    downloaded_path = str(c)
                    break

        file_size_str = "Concluído"
        file_name = "Arquivo salvo"
        
        if downloaded_path and os.path.exists(downloaded_path):
            downloaded_path = ensure_mp4_compatibility(downloaded_path)
            size_bytes = os.path.getsize(downloaded_path)
            file_size_str = format_bytes(size_bytes)
            file_name = os.path.basename(downloaded_path)

        success_table = Table(show_header=False, box=None, padding=(0, 1))
        success_table.add_column("Campo", style="bold green", width=18)
        success_table.add_column("Info", style="bright_white")

        success_table.add_row("✅ Status:", "[bold green]Download concluído com sucesso![/bold green]")
        success_table.add_row("📄 Arquivo:", f"[bold white]{escape(file_name)}[/bold white]")
        success_table.add_row("📦 Tamanho Final:", f"[bold cyan]{file_size_str}[/bold cyan]")
        success_table.add_row("📁 Pasta Salva:", f"[yellow]{BASE_DIR}[/yellow]")
        success_table.add_row("⏱️ Tempo Total:", f"{elapsed:.1f}s")

        console.print(Panel(
            success_table,
            title="[bold green]🎉 Sucesso![/bold green]",
            border_style="green",
            padding=(1, 2)
        ))
        return True

    except Exception as e:
        console.print()
        err_msg = str(e)
        
        # Se for o erro 403 Forbidden, oferece solução direcionada
        if "403" in err_msg or "Forbidden" in err_msg:
            console.print(Panel(
                "[bold red]❌ Erro 403: Acesso Proibido pelo YouTube[/bold red]\n\n"
                "O YouTube bloqueou a requisição anônima de dados de vídeo.\n\n"
                "[bold yellow]Como resolver:[/bold yellow]\n"
                "1. Atualizamos o yt-dlp e ativamos o decodificador de JavaScript.\n"
                "2. Se o vídeo exigir confirmação humana ou de idade, você pode autenticar com seu navegador.\n"
                "3. Você também pode colocar um arquivo [bold cyan]cookies.txt[/bold cyan] nesta mesma pasta.",
                title="[bold red]HTTP Error 403: Forbidden[/bold red]",
                border_style="red",
                padding=(1, 2)
            ))
            
            retry_cookie = Prompt.ask(
                "\n[bold yellow]Deseja tentar agora com cookies de um navegador?[/bold yellow]",
                choices=["chrome", "safari", "firefox", "brave", "nao"],
                default="nao"
            )
            if retry_cookie != "nao":
                opts["cookiesfrombrowser"] = (retry_cookie,)
                console.print(f"[bold cyan]🔄 Tentando novamente com cookies do {retry_cookie.title()}...[/bold cyan]")
                return perform_download(url, opts, video_info)
        else:
            console.print(Panel(
                f"[bold red]❌ Falha no download:[/bold red]\n\n{escape(err_msg)}\n\n"
                "[yellow]Dicas de solução:[/yellow]\n"
                "• Verifique se a URL está correta e o vídeo está público.\n"
                "• Tente novamente selecionando outra qualidade ou formato de áudio.",
                title="[bold red]Erro Durante o Download[/bold red]",
                border_style="red",
                padding=(1, 2)
            ))
        return False


def open_folder_in_finder():
    """Abre a pasta atual no Finder do macOS."""
    try:
        subprocess.run(["open", str(BASE_DIR)], check=True)
        console.print(f"[green]📂 Pasta aberta no Finder:[/green] {BASE_DIR}")
    except Exception as e:
        console.print(f"[red]Erro ao abrir pasta:[/red] {e}")


def main():
    """Fluxo principal interativo do terminal."""
    selected_browser_cookie = None

    while True:
        try:
            display_banner(selected_browser_cookie)
            
            console.print("[bold yellow]Menu de Ações:[/bold yellow]")
            console.print(" • Cole a [bold cyan]URL do YouTube[/bold cyan] para baixar")
            console.print(" • Digite [bold magenta]'c'[/bold magenta] para alternar cookies do navegador")
            console.print(" • Digite [bold magenta]'a'[/bold magenta] para abrir a pasta de downloads no Finder")
            console.print(" • Digite [bold red]'q'[/bold red] para sair\n")

            url = Prompt.ask("[bold white]🔗 Cole a URL do YouTube[/bold white]").strip()

            if not url:
                continue

            if url.lower() in ["q", "quit", "exit", "sair"]:
                console.print("\n[bold yellow]👋 Até logo! Bons downloads.[/bold yellow]\n")
                sys.exit(0)

            if url.lower() in ["a", "abrir", "open"]:
                open_folder_in_finder()
                input("\nPressione [Enter] para continuar...")
                continue

            if url.lower() in ["c", "cookie", "cookies"]:
                console.print("\n[bold yellow]Selecione o navegador para autenticar requisições:[/bold yellow]")
                console.print("[1] Google Chrome")
                console.print("[2] Safari")
                console.print("[3] Mozilla Firefox")
                console.print("[4] Brave Browser")
                console.print("[0] Desativar cookies")
                c_choice = Prompt.ask("Escolha", choices=["0", "1", "2", "3", "4"], default="0")
                browser_map = {"1": "chrome", "2": "safari", "3": "firefox", "4": "brave", "0": None}
                selected_browser_cookie = browser_map[c_choice]
                if selected_browser_cookie:
                    console.print(f"[green]✅ Cookies do {selected_browser_cookie.title()} ativados![/green]")
                else:
                    console.print("[yellow]Cookies desativados.[/yellow]")
                time.sleep(1)
                continue

            # Obtenção de informações do vídeo
            with console.status("[bold cyan]🔍 Conectando ao YouTube e buscando dados...[/bold cyan]", spinner="dots"):
                try:
                    info = fetch_video_info(url, browser_cookie=selected_browser_cookie)
                except Exception as err:
                    console.print(Panel(
                        f"[bold red]Não foi possível acessar a URL informada:[/bold red]\n{err}\n\n"
                        "Verifique se o link está correto (ex: https://www.youtube.com/watch?v=...)",
                        title="[bold red]URL Inválida ou Inacessível[/bold red]",
                        border_style="red"
                    ))
                    input("\nPressione [Enter] para tentar novamente...")
                    continue

            # Mostra dados do vídeo/playlist
            is_playlist = display_info_card(info)
            download_full_playlist = False

            if is_playlist:
                console.print("\n[bold yellow]📋 Este link contém uma Playlist:[/bold yellow]")
                console.print("[1] Baixar apenas este vídeo específico")
                console.print("[2] Baixar a playlist inteira")
                pl_choice = Prompt.ask("Escolha", choices=["1", "2"], default="1")
                download_full_playlist = (pl_choice == "2")

            # Seleciona formato e qualidade
            format_choice, quality_choice = choose_format_and_quality()
            if not format_choice:
                continue

            # Configura opções do yt-dlp
            opts = build_options(
                format_choice,
                quality_choice,
                is_playlist=download_full_playlist,
                browser_cookie=selected_browser_cookie
            )

            # Executa o download com barra de progresso visual
            perform_download(url, opts, info)

            # Pergunta se deseja baixar outro
            console.print("\n[bold yellow]O que deseja fazer agora?[/bold yellow]")
            console.print("[1] 📥 Baixar outro vídeo")
            console.print("[2] 📂 Abrir pasta de downloads no Finder")
            console.print("[3] 🚪 Sair")
            
            next_action = Prompt.ask("Escolha", choices=["1", "2", "3"], default="1")
            if next_action == "2":
                open_folder_in_finder()
                input("\nPressione [Enter] para continuar...")
            elif next_action == "3":
                console.print("\n[bold yellow]👋 Até logo![/bold yellow]\n")
                sys.exit(0)

        except KeyboardInterrupt:
            console.print("\n\n[bold yellow]⚠️ Operação cancelada pelo usuário (Ctrl+C).[/bold yellow]")
            confirm = Prompt.ask("Deseja realmente sair do programa?", choices=["s", "n"], default="s")
            if confirm.lower() == "s":
                console.print("\n[bold red]Encerrado.[/bold red]\n")
                sys.exit(0)
            continue


if __name__ == "__main__":
    main()