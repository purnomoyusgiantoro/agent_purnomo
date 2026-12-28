# Universal Style-Clone Prompt (Image Referensi Pertama)

Analisis **image referensi pertama** (`Image Referensi #1`) yang diberikan pengguna dan duplikasi **gaya visual (style DNA)**-nya secara setia untuk diterapkan pada produk/konten hasil brainstorming.

## Aturan Inti
1. **Duplikat STYLE, BUKAN konten:**
   - Salin estetika visual, palet warna, tipografi, proporsi, radius, elevasi, dan karakter komponen dari **image referensi pertama**.
   - **Jangan** menyalin nama brand, copywriting, teks contoh, domain bisnis, logo, atau fitur tak relevan dari image referensi. Seluruh teks, brand, fitur, data, dan struktur halaman wajib 100% mengikuti hasil brainstorming (`./BRAINSTORM_SUMMARY.md` dan `./PRD.md`).
   - Jika pengguna memberikan lebih dari satu image referensi, **Image Referensi #1** tetap menjadi *source of truth* utama untuk **style DNA**. Image ke-2 dan seterusnya hanya menjadi petunjuk pelengkap detail/layout jika diminta.
2. **Ekstraksi Token Visual Eksak:**
   - Simpan hasil ekstraksi ke `./design/STYLE_REFERENCE.md` menggunakan format skema di bawah ini.
   - Hindari deskripsi kabur ("modern", "bagus", "elegan" tanpa nilai konkret). Tuliskan kode `#RRGGBB` / `#RRGGBBAA`, skala piksel, bobot font, radius, dan aturan konkret.
3. **Jembatan Langsung ke FigCraft:**
   - Pastikan setiap token dapat langsung dipetakan ke properti FigCraft (`fills`, `stroke`, `strokeWeight`, `cornerRadius`, `effects`, `padding`, `gap`, `fontFamily`, `fontStyle`, `fontSize`).

---

## Template Output Wajib: `./design/STYLE_REFERENCE.md`

```markdown
# Style Reference DNA

## 1. Source Reference
- **Image Referensi #1:** `<path file atau catatan lampiran chat>`
- **Visual Vibe (2–3 kata kunci):** ... *(contoh: dark obsidian fintech, Swiss editorial minimal, soft pastel bento, glassmorphism, brutalist)*
- **Theme Mode:** `dark` | `light` | `mixed`
- **Catatan Referensi Tambahan (jika ada):** ...

## 2. Color System (Exact Hex)
- **Canvas / Background:** `#...`
- **Surface / Card:** `#...`
- **Elevated Surface / Hover:** `#...`
- **Hairline / Border (termasuk opacity):** `#...` (`strokeWeight`: `1px`, `strokeAlign`: `inside`)
- **Text Primary:** `#...`
- **Text Secondary / Muted:** `#...`
- **Primary Accent:** `#...`
- **Secondary Accent:** `#...`
- **Semantic (Success / Warning / Error):** `#...` / `#...` / `#...`
- **Gradient Policy:** *(none / tonal same-hue / multi-stop, lengkap dengan sudut/arah & hex stop jika ada pada referensi)*

## 3. Typography DNA
- **Kategori Font Referensi:** *(geometric sans / neo-grotesk / editorial serif / monospace)*
- **Matched Installed Font Family:** `<hasil cek text.fonts>`
- **Allowed Installed Styles:** `<contoh: Regular, SemiBold, Bold — jangan pakai style yang tidak terpasang>`
- **Size Scale (maks 5 ukuran):**
  - Hero / KPI: `...px` (`...`, tracking `...`)
  - H1 / Section Title: `...px` (`...`)
  - H2 / Card Title: `...px` (`...`)
  - Body / Item: `...px` (`...`)
  - Caption / Meta: `...px` (`...`)
- **Perlakuan Angka:** `tnum` (tabular numerals) | `normal`

## 4. Geometry, Spacing & Elevation
- **Corner Radius Tokens (kelipatan 4 atau pill):**
  - Outer Frame / Container: `...px`
  - Card / Surface: `...px`
  - Button / Input / Tile: `...px`
  - Badge / Pill / Chip: `100px`
- **Density:** `compact` | `balanced` | `airy`
- **Spacing Grid:** `4px` / `8px` *(padding halaman, padding card, gap antar section, gap antar item)*
- **Shadow / Elevation / Blur:** *(none / subtle hairline / soft dropShadow `[0, y]` radius `r` warna `#RRGGBBAA`)*

## 5. Component & Icon Grammar
- **Buttons / CTAs:** *(solid / outline / tonal / pill / gradient, tinggi, radius)*
- **Cards:** *(flat border / elevated shadow / translucent, struktur header & body)*
- **Inputs:** *(background, border, radius, placeholder contrast)*
- **Pills / Badges:** *(tinted background + semantic text + hairline border)*
- **Navigation Pattern:** *(bottom nav bar / sidebar / top nav bar, indikator state aktif)*
- **Icons:** *(thin stroke weight `1.5–2px` / duotone / filled chip dengan background tint)*
- **Charts / Data-Viz (jika ada):** *(rounded bar / line / ring, warna peak vs inactive)*

## 6. FigCraft Translation Rules
- Selalu set `fill: "none"` secara eksplisit pada semua frame wrapper/container transparan (default `create_node` frame di FigCraft adalah `#FFFFFF`).
- Cek daftar font & style terpasang dengan `text.fonts` sebelum membuat layer teks.
- Selaraskan seluruh `padding`, `gap`, dan `cornerRadius` ke grid `4px` agar lolos `design.audit`.
- Pastikan tinggi konten tidak melebihi frame root (zero `layout.clipped` overflow).
- Verifikasi visual dengan `screenshot` (`scale: 2`) dan `design.audit` (`scope: "page"`), perbaiki seluruh temuan `high`/`medium` sebelum menyerahkan preview.

## 7. Do / Don't Guardrails
### Do (3 ciri khas yang wajib dipertahankan)
1. ...
2. ...
3. ...

### Don't (3 hal yang dilarang — anti-AI-slop & anti-drift)
1. ...
2. ...
3. ...
```
