# Universal Style-Clone Prompt (STYLE ONLY — Zero Layout Cloning)

Analisis gambar referensi yang diberikan pengguna dan ekstrak **gaya visual (Style DNA)**-nya secara eksak tanpa pernah meniru struktur tampilan, grid, posisi komponen, atau kontennya.

## Aturan Inti (WAJIB)
1. **Hard Decoupling — STYLE ONLY, ZERO LAYOUT CLONING:**
   - **BOLEH disalin (Sensory Style Grammar):** palet warna semantik, kontras & temperatur warna, karakter material permukaan (*matte*, *paper*, *gloss*, *refractive glass*), arah cahaya & elevasi, pasangan tipografi + rasio skala, disiplin radius & ketebalan border, *motion feel*, dan **art direction foto/aset**.
   - **DILARANG disalin (Layout & Konten):** jumlah/posisi kolom, struktur hero (*split kiri-kanan*, *3 kolom*, posisi badge/tombol), urutan section, tata letak navbar, bentuk grid kartu, nama brand, logo, copywriting, atau objek/domain bisnis dari gambar referensi.
   - Seluruh struktur halaman, navigasi, dan komposisi section **WAJIB** dirancang murni dari `./PRD.md` ke `./design/IA_BLUEPRINT.md` tanpa melihat susunan layout gambar referensi.
2. **Mode Multi-Referensi (Synthesize by Role):**
   - **Single Reference:** 1 gambar menjadi sumber Style DNA tunggal (`./design/tokens.json`).
   - **Multi-Reference Role Split:** Jika pengguna memberi beberapa gambar untuk 1 desain, tetapkan peran masing-masing secara eksplisit (misal: `Ref #1` = Material & Lighting, `Ref #2` = Typography, `Ref #3` = Surface/Glass Effect) — jangan mencampur layout-nya.
   - **Multi-Theme Variants:** Jika pengguna meminta tema terpisah per gambar referensi, buat 1 file token komputabel per tema (`./design/tokens.<theme>.json`) + 1 file utama `./design/tokens.json`.
3. **Art Direction Aset Visual (Anti-Screenshot Jomplang & 100% FigCraft MCP):**
   - Catat aturan pencahayaan, temperatur warna, dan gaya vektor/ilustrasi/geometri agar setiap aset visual hero pada produk akhir menyatu dengan palet & mood tema.
   - Seluruh aset visual kustom **WAJIB dirancang & diekspor langsung dari FigCraft MCP (`codemode.export_`)** — **dilarang menggunakan Nano Banana / `image-generator`**.
   - **Dilarang** menempelkan screenshot mentah yang warna/temanya bertabrakan (misal: kotak screenshot gelap kontras tinggi di atas kanvas terang atmosferik).
4. **Dual Output Contract (Prosa + Token Komputabel):**
   - Wajib menghasilkan **DUA** artefak sekaligus:
     1. `./design/STYLE_REFERENCE.md` — panduan Style DNA, Dials (`ENERGY` / `RHYTHM` / `MOTION`), Art Direction Aset, dan guardrail Anti-Layout-Clone.
     2. `./design/tokens.json` — kontrak token W3C-style yang siap dikonsumsi langsung oleh FigCraft, CSS Custom Properties, dan Tailwind CSS (mencegah *token drift*).

---

## Template Output 1: `./design/STYLE_REFERENCE.md`

```markdown
# Style Reference DNA (Style Only — Zero Layout Cloning)

## 1. Source Reference & Synthesis Mode
- **Mode:** `single` | `multi-role-synthesis` | `multi-theme`
- **Daftar Referensi & Peran:**
  - `Ref #1` (`<path/lampiran>`): `<peran style, mis. material & lighting>`
  - *(opsional)* `Ref #2`: `<peran style, mis. typography>`
- **Visual Vibe (2-3 kata kunci):** ...
- **Theme Mode:** `dark` | `light` | `mixed`
- **Dials (1=Calm, 2=Balanced, 3=Bold):** `ENERGY: ...` / `RHYTHM: ...` / `MOTION: ...`

## 2. Color & Surface Material System
- **Canvas / Background:** `#...` *(alasan penggunaan & temperatur warna)*
- **Surface / Card Material:** `matte solid` | `crisp paper` | `tinted tonal` | `refractive glass` — `#...`
- **Elevated / Active Surface:** `#...`
- **Hairline / Border:** `#...` (`1px`, `inside`)
- **Text Primary / Muted (WCAG AA >= 4.5:1):** `#...` / `#...`
- **Primary Accent (dipakai selektif):** `#...`
- **Semantic (Success / Warning / Error):** `#...` / `#...` / `#...`
- **Lighting & Gradient Policy:** *(arah cahaya, radial studio / sky mist / none, beserta alasan hierarki)*

## 3. Typography DNA
- **Pairing Karakter:** Display `<kategori>` + Body `<kategori>` + *(opsional)* Editorial/Mono `<kategori>`
- **Matched Fonts (Web & FigCraft `text.fonts`):** ...
- **Allowed Installed Styles:** ... *(jangan memakai style yang tidak terpasang)*
- **Type Scale (maks 5-6 ukuran):** Hero, H1, H2, Body, Caption
- **Numeric Treatment:** `tabular-nums` | `normal`

## 4. Geometry, Spacing & Elevation
- **Radius Tokens (kelipatan 4px / pill selektif):** Outer, Card, Control, Pill
- **Density:** `compact` | `balanced` | `airy`
- **Spacing Scale:** `4px` / `8px` grid
- **Shadow / Blur Policy (Dose Cap):** *(di elemen mana shadow/blur boleh muncul — bukan global)*

## 5. Asset & Photography Art Direction
- **Arah Cahaya & Mood Aset Hero:** ...
- **Color Grading / Backdrop Aset:** ...
- **Aturan Keselarasan:** *Rancang & ekspor aset hero khusus untuk domain produk langsung dari FigCraft MCP (`codemode.export_`) agar menyatu dengan kanvas; dilarang menggunakan Nano Banana / `image-generator` maupun menempel screenshot mentah yang bertabrakan tema.*

## 6. Anti-Layout-Clone Guardrails
### Do (3 ciri STYLE yang wajib dipertahankan)
1. ...
2. ...
3. ...

### Don't (Struktur dari referensi yang DILARANG ditiru + anti-AI-slop)
1. Jangan meniru susunan kolom / hero split / urutan section / posisi badge dari referensi.
2. Jangan meniru objek, brand, atau domain bisnis dari referensi.
3. Jangan meng-hardcode warna/font liar di luar `./design/tokens.json`.
```

---

## Template Output 2: `./design/tokens.json`

```json
{
  "meta": {
    "name": "<product-or-theme-name>",
    "mode": "dark | light",
    "dials": { "energy": 2, "rhythm": 2, "motion": 1 }
  },
  "color": {
    "bg": { "canvas": "#...", "subtle": "#..." },
    "surface": { "default": "#...", "elevated": "#...", "glass": "rgba(...)" },
    "border": { "default": "rgba(...)", "strong": "rgba(...)" },
    "ink": { "primary": "#...", "muted": "#...", "inverse": "#..." },
    "accent": { "primary": "#...", "onPrimary": "#..." },
    "semantic": { "success": "#...", "warning": "#...", "error": "#..." }
  },
  "typography": {
    "display": { "family": "...", "weight": 700, "tracking": "-0.025em" },
    "body": { "family": "...", "weight": 400, "lineHeight": 1.6 },
    "accent": { "family": "...", "style": "normal | italic" },
    "mono": { "family": "..." },
    "scale": { "hero": "clamp(...)", "h2": "...", "body": "1rem", "caption": "0.75rem" }
  },
  "radius": { "outer": "24px", "card": "20px", "control": "12px", "pill": "9999px" },
  "spacing": { "unit": "4px", "card": "24px", "section": "80px" },
  "elevation": { "card": "none", "focus": "..." },
  "motion": { "easing": "cubic-bezier(0.22, 1, 0.36, 1)", "duration": "220ms" }
}
```
