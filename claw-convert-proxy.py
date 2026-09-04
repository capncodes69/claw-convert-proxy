#!/usr/bin/env python3
"""
claw-convert-proxy — konversi Clawbrowser API key menjadi raw proxy URL.

Pemakaian:
    claw-convert-proxy <API_KEY> [opsi]

Opsi:
    -c, --country CC     Kode negara ISO (SG, US, JP, GB, DE, ...)
    -s, --sid ID         Session ID untuk sticky proxy (IP tetap)
    -r, --rotating       Rotating proxy (tanpa session ID)
    -n, --count N        Buat N proxy sekaligus (session ID otomatis)
    --check              Uji koneksi & tampilkan IP egress
    -f, --format FMT     Format output: url | json | csv | curl (default: url)
    -o, --output FILE    Simpan hasil ke file
    -q, --quiet          Hanya cetak proxy URL (tanpa header)
    -h, --help           Tampilkan bantuan

Contoh:
    claw-convert-proxy KEY123 -c SG -s ses01
    claw-convert-proxy KEY123 -c SG -s ses01 --check
    claw-convert-proxy KEY123 -c US -n 5
    claw-convert-proxy KEY123 -c JP -r
    claw-convert-proxy KEY123 -c SG -n 3 -f json -o proxies.json
"""

from __future__ import annotations

import argparse
import json
import sys
import urllib.error
import urllib.request
from dataclasses import dataclass, asdict
from typing import Any

API_BASE = "https://api.clawbrowser.ai"
SESSION_ENDPOINT = f"{API_BASE}/v1/proxy/session"
IP_CHECK_URL = "http://ip-api.com/json"
TIMEOUT = 15

# --- Warna terminal ---
_TTY = sys.stdout.isatty()
BLUE = "\033[1;34m" if _TTY else ""
GREEN = "\033[1;32m" if _TTY else ""
YELLOW = "\033[1;33m" if _TTY else ""
RED = "\033[1;31m" if _TTY else ""
DIM = "\033[2m" if _TTY else ""
OFF = "\033[0m" if _TTY else ""


def log(msg: str) -> None:
    print(f"{BLUE}==>{OFF} {msg}", file=sys.stderr)


def ok(msg: str) -> None:
    print(f"{GREEN}  \u2714{OFF} {msg}", file=sys.stderr)


def warn(msg: str) -> None:
    print(f"{YELLOW}  !{OFF} {msg}", file=sys.stderr)


def die(msg: str, code: int = 1) -> None:
    print(f"{RED}  \u2718{OFF} {msg}", file=sys.stderr)
    sys.exit(code)


@dataclass
class Proxy:
    """Representasi satu proxy hasil konversi."""

    url: str
    scheme: str
    host: str
    port: int
    username: str
    password: str
    country: str | None = None
    sid: str | None = None
    sticky: bool = False

    def masked(self) -> str:
        return f"{self.scheme}://{self.username}:***@{self.host}:{self.port}"

    def as_curl(self) -> str:
        return f'curl -x "{self.url}" https://ipinfo.io/json'


def fetch_session(api_key: str) -> dict[str, Any]:
    """Ambil kredensial proxy dasar dari API Clawbrowser."""
    req = urllib.request.Request(SESSION_ENDPOINT)
    req.add_header("Authorization", f"Bearer {api_key}")
    req.add_header("Accept", "application/json")

    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as res:
            return json.loads(res.read())
    except urllib.error.HTTPError as e:
        if e.code == 401:
            die("API key tidak valid atau kedaluwarsa (HTTP 401).")
        if e.code == 429:
            die("Rate limit terlampaui (HTTP 429). Coba lagi nanti.")
        die(f"Permintaan API gagal (HTTP {e.code}).")
    except urllib.error.URLError as e:
        die(f"Tidak dapat menghubungi API: {e.reason}")
    except json.JSONDecodeError:
        die("Respons API bukan JSON yang valid.")
    raise AssertionError("unreachable")


def build_proxy(
    data: dict[str, Any],
    country: str | None = None,
    sid: str | None = None,
) -> Proxy:
    """Bangun objek Proxy dari data sesi, dengan country & sid opsional."""
    base_user = data.get("username")
    password = data.get("password")
    host = data.get("host")
    port = data.get("port")

    if not all([base_user, password, host, port]):
        die("Respons API tidak memuat kredensial proxy yang lengkap.")

    # Bersihkan parameter bawaan agar tidak duplikat
    username = str(base_user)
    for marker in ("-country-", "-sid-", "-filter-"):
        if marker in username:
            username = username.split(marker)[0]
            break

    if country:
        username = f"{username}-country-{country.upper()}"
    if sid:
        username = f"{username}-sid-{sid}"

    scheme = data.get("type") or "http"
    url = f"{scheme}://{username}:{password}@{host}:{port}"

    return Proxy(
        url=url,
        scheme=scheme,
        host=str(host),
        port=int(port),
        username=username,
        password=str(password),
        country=country.upper() if country else None,
        sid=sid,
        sticky=bool(sid),
    )


def check_egress(proxy: Proxy) -> dict[str, Any] | None:
    """Uji proxy dan kembalikan informasi IP egress."""
    handler = urllib.request.ProxyHandler({"http": proxy.url, "https": proxy.url})
    opener = urllib.request.build_opener(handler)
    req = urllib.request.Request(IP_CHECK_URL, headers={"User-Agent": "curl/8.0.0"})

    try:
        with opener.open(req, timeout=TIMEOUT) as res:
            return json.loads(res.read())
    except Exception:
        return None


def render(proxies: list[Proxy], fmt: str, quiet: bool) -> str:
    """Format daftar proxy sesuai format yang diminta."""
    if fmt == "url":
        return "\n".join(p.url for p in proxies)

    if fmt == "json":
        return json.dumps([asdict(p) for p in proxies], indent=2)

    if fmt == "csv":
        rows = ["url,host,port,username,password,country,sid,sticky"] if not quiet else []
        for p in proxies:
            rows.append(
                f"{p.url},{p.host},{p.port},{p.username},{p.password},"
                f"{p.country or ''},{p.sid or ''},{p.sticky}"
            )
        return "\n".join(rows)

    if fmt == "curl":
        return "\n".join(p.as_curl() for p in proxies)

    die(f"Format tidak dikenal: {fmt}")
    raise AssertionError("unreachable")


def parse_args(argv: list[str]) -> argparse.Namespace:
    p = argparse.ArgumentParser(
        prog="claw-convert-proxy",
        description="Konversi Clawbrowser API key menjadi raw proxy URL.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=(
            "Contoh:\n"
            "  claw-convert-proxy KEY123 -c SG -s ses01\n"
            "  claw-convert-proxy KEY123 -c SG -s ses01 --check\n"
            "  claw-convert-proxy KEY123 -c US -n 5\n"
            "  claw-convert-proxy KEY123 -c JP -r\n"
            "  claw-convert-proxy KEY123 -c SG -n 3 -f json -o proxies.json\n"
        ),
    )
    p.add_argument("api_key", help="Clawbrowser API key")
    p.add_argument("-c", "--country", help="Kode negara ISO (SG, US, JP, ...)")
    p.add_argument("-s", "--sid", help="Session ID untuk sticky proxy")
    p.add_argument("-r", "--rotating", action="store_true", help="Rotating proxy (tanpa sid)")
    p.add_argument("-n", "--count", type=int, default=1, help="Jumlah proxy (default: 1)")
    p.add_argument("--check", action="store_true", help="Uji koneksi & tampilkan IP egress")
    p.add_argument(
        "-f",
        "--format",
        default="url",
        choices=["url", "json", "csv", "curl"],
        help="Format output (default: url)",
    )
    p.add_argument("-o", "--output", help="Simpan hasil ke file")
    p.add_argument("-q", "--quiet", action="store_true", help="Hanya cetak proxy URL")
    return p.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])

    if args.count < 1:
        die("--count minimal 1.")
    if args.rotating and args.sid:
        die("--rotating dan --sid tidak dapat digabung.")
    if args.count > 1 and args.sid:
        die("--sid tidak dapat digabung dengan --count (session ID dibuat otomatis).")

    if not args.quiet:
        log("Mengambil kredensial proxy...")

    data = fetch_session(args.api_key)

    # Tentukan session ID untuk setiap proxy
    if args.rotating:
        sids: list[str | None] = [None] * args.count
    elif args.count > 1:
        sids = [f"ses{i:02d}" for i in range(1, args.count + 1)]
    else:
        sids = [args.sid or "ses01"]

    proxies = [build_proxy(data, country=args.country, sid=s) for s in sids]

    if not args.quiet:
        mode = "rotating" if args.rotating else "sticky"
        target = args.country.upper() if args.country else "auto"
        ok(f"{len(proxies)} proxy dibuat (mode: {mode}, negara: {target})")

        if args.rotating:
            warn("Rotating proxy mengubah IP setiap request; hindari untuk sesi login.")

    # Uji koneksi bila diminta
    if args.check:
        if not args.quiet:
            log("Menguji IP egress...")

        failed = 0
        for i, proxy in enumerate(proxies, 1):
            info = check_egress(proxy)
            if info is None:
                warn(f"[{i}/{len(proxies)}] Gagal terhubung: {proxy.masked()}")
                failed += 1
                continue

            ip = info.get("query", "?")
            city = info.get("city", "?")
            cc = info.get("countryCode", "?")
            isp = info.get("isp", "?")
            ok(f"[{i}/{len(proxies)}] {ip} ({city}, {cc}) - {isp}")

        if failed == len(proxies):
            die("Semua proxy gagal diuji.")
        if failed:
            warn(f"{failed} dari {len(proxies)} proxy gagal diuji.")

    # Keluarkan hasil
    out = render(proxies, args.format, args.quiet)

    if args.output:
        try:
            with open(args.output, "w") as f:
                f.write(out + "\n")
        except OSError as e:
            die(f"Gagal menulis file: {e}")
        ok(f"Tersimpan: {args.output}")
    else:
        print(out)

    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print(file=sys.stderr)
        die("Dibatalkan.", code=130)
