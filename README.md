# claw-convert-proxy

Konversi Clawbrowser API key menjadi raw proxy URL yang siap dipakai.

> **Private tool** — tidak untuk dipublikasikan.

---

## Instalasi

```bash
ln -sf /home/fathur/Developer/Environment/Tools/scripts/claw-convert-proxy/claw-convert-proxy.sh \
       ~/.local/bin/claw-convert-proxy
```

Versi bash single-file (`claw-convert-proxy.sh`) — dependensi hanya `curl` + `jq`.

Tanpa dependensi eksternal — versi Python 3.10+ (stdlib): `claw-convert-proxy.py`.

---

## Pemakaian

```
claw-convert-proxy <API_KEY> [opsi]
```

| Opsi | Deskripsi |
|---|---|
| `-c`, `--country CC` | Kode negara ISO (SG, US, JP, GB, DE, ...) |
| `-s`, `--sid ID` | Session ID untuk sticky proxy (IP tetap) |
| `-r`, `--rotating` | Rotating proxy (IP berubah tiap request) |
| `-n`, `--count N` | Buat N proxy sekaligus (session ID otomatis) |
| `--check` | Uji koneksi & tampilkan IP egress |
| `-f`, `--format FMT` | `url` \| `json` \| `csv` \| `curl` (default: `url`) |
| `-o`, `--output FILE` | Simpan hasil ke file |
| `-q`, `--quiet` | Hanya cetak proxy (tanpa header — cocok untuk pipe) |

Default: sticky dengan `sid=ses01`.

---

## Contoh

### Satu proxy sticky

```bash
claw-convert-proxy KEY123 -c SG -s ses01
```

```
==> Mengambil kredensial proxy...
  ✔ 1 proxy dibuat (mode: sticky, negara: SG)
http://claw_xxx-country-SG-sid-ses01:yyy@gate.nodemaven.com:8080
```

### Verifikasi IP egress

```bash
claw-convert-proxy KEY123 -c SG -s ses01 --check
```

```
  ✔ [1/1] 116.15.24.164 (Singapore, SG) - Singtel Fibre Broadband
```

### Beberapa proxy sekaligus

```bash
claw-convert-proxy KEY123 -c US -n 3 --check
```

```
  ✔ [1/3] 208.56.141.173 (Hazard, US) - Thacker-Grigsby Communications
  ✔ [2/3] 67.85.148.37 (Paterson, US) - Cablevision Systems Corp.
  ✔ [3/3] 50.106.173.63 (Scott Depot, US) - Frontier Communications
```

Session ID dibuat otomatis: `ses01`, `ses02`, `ses03`.

### Rotating proxy

```bash
claw-convert-proxy KEY123 -c JP -r
```

### Simpan ke file

```bash
claw-convert-proxy KEY123 -c SG -n 10 -f json -o proxies.json
claw-convert-proxy KEY123 -c SG -n 10 -f csv  -o proxies.csv
```

### Pipe ke tool lain

```bash
# Langsung ke myfreebuff
claw-convert-proxy KEY123 -c SG -s ses01 -q | \
  xargs -I{} myfreebuff proxy --proxy "{}" --check

# Ke variabel shell
PROXY=$(claw-convert-proxy KEY123 -c SG -s ses01 -q)
curl -x "$PROXY" https://ipinfo.io/json
```

### Generate command curl siap pakai

```bash
claw-convert-proxy KEY123 -c SG -s ses01 -f curl -q
```

```
curl -x "http://claw_xxx-country-SG-sid-ses01:yyy@gate.nodemaven.com:8080" https://ipinfo.io/json
```

---

## Format Output

### `url` (default)

```
http://claw_xxx-country-SG-sid-ses01:yyy@gate.nodemaven.com:8080
```

### `json`

```json
[
  {
    "url": "http://claw_xxx-country-SG-sid-ses01:yyy@gate.nodemaven.com:8080",
    "scheme": "http",
    "host": "gate.nodemaven.com",
    "port": 8080,
    "username": "claw_xxx-country-SG-sid-ses01",
    "password": "yyy",
    "country": "SG",
    "sid": "ses01",
    "sticky": true
  }
]
```

### `csv`

```
url,host,port,username,password,country,sid,sticky
http://...,gate.nodemaven.com,8080,claw_xxx-country-SG-sid-ses01,yyy,SG,ses01,True
```

### `curl`

```
curl -x "http://..." https://ipinfo.io/json
```

---

## Sticky vs Rotating

| Mode | Perintah | Perilaku |
|---|---|---|
| **Sticky** | `-s ses01` (default) | IP tetap selama session ID sama |
| Rotating | `-r` | IP berubah setiap request |

Gunakan **sticky** untuk apa pun yang butuh sesi login persisten. Rotating hanya untuk scraping atau request one-off.

---

## Integrasi dengan myfreebuff

```bash
# Ambil proxy sticky, langsung login Freebuff
PROXY=$(claw-convert-proxy KEY123 -c SG -s freebuff01 -q)

myfreebuff proxy --proxy "$PROXY" --check
myfreebuff proxy --proxy "$PROXY" login
myfreebuff proxy --proxy "$PROXY"
```

---

## Catatan

- API key **tidak** disimpan di mana pun — selalu diteruskan sebagai argumen
- Parameter bawaan pada username dari API (`-country-`, `-sid-`, `-filter-`) dibersihkan agar tidak duplikat
- `--check` memakai `ip-api.com`; proxy tetap valid meski pengujian gagal karena limit endpoint tersebut
- Exit code: `0` sukses, `1` error, `130` dibatalkan (Ctrl+C)
