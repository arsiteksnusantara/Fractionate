Analisis teknis berikut memetakan lima risiko kritis dalam membangun **FRACTIONATE: Refinery Operations** sebagai aplikasi *native* Windows menggunakan Free Pascal (FPC) dan Lazarus IDE, beserta solusi implementatifnya di ekosistem LCL.

---

### 1. Risiko Rendering Visual & UI

* **Risiko:**
Menggambar kanvas P&ID interaktif (animasi aliran pipa, gradien panas, partikel *flare*) bersamaan dengan grafik telemetri *real-time* menggunakan kontrol LCL standar (`TImage`, `TPaintBox` dengan GDI `TCanvas`) akan memicu *bottleneck* CPU, *flickering* (kedipan layar), dan potensi kebocoran *GDI Handle* Windows. Selain itu, komponen grafik standar seperti `TAChart` akan mengalami penurunan *frame rate* drastis jika terus-menerus menumpuk ribuan titik data baru di setiap *tick* simulasi.
* **Solusi:**
* **Gunakan `BGRABitmap` + `TBGRAVirtualScreen` (dari paket `BGRAControls`):** Komponen ini sudah mendukung *double-buffering* secara *native* dan jauh lebih cepat daripada GDI standar. Terapkan teknik **Static Background Caching**: render denah pipa statis sekali saja ke satu objek `TBGRABitmap` latar, lalu salin (*PutImage*) ke kanvas utama sebelum menggambar elemen dinamis (aliran fluida, level tangki, partikel) di atasnya.
* **Optimasi `TAChart` untuk Telemetri:** Gunakan `TUserDefinedChartSource` yang terhubung ke *Ring Buffer* (array melingkar berukuran tetap, misalnya maksimal 200–300 titik data terakhir) agar memori tidak membengkak. Batasi pembaruan grafik (*chart refresh*) di kisaran 5–10 FPS—cukup mulus untuk mata manusia membaca tren suhu/tekanan tanpa membebani CPU.
* **Opsi Akselerasi GPU:** Jika jumlah partikel asap/api dan ukuran denah kilang membesar di tahap pengembangan lanjut, migrasi kanvas utama ke **`TBGLVirtualScreen`** (ekstensi OpenGL bawaan `BGRABitmap`) agar seluruh proses *blending* dan *scaling* ditangani GPU.



---

### 2. Risiko Performa dan Mesin Simulasi

* **Risiko:**
Menjalankan kalkulasi termodinamika, keseimbangan massa fluida, dan *event* acak di dalam `TTimer.OnTimer` pada *Main Thread* (UI Thread) akan memblokir *Windows Message Loop*. Akibatnya, aplikasi terasa *lag*, input lambat, atau muncul status *"Not Responding"* saat simulasi dipercepat (mode 4x). Selain itu, `TTimer` di Windows memiliki resolusi rendah (~15,6 ms) dan tidak akurat untuk simulasi fisika.
* **Solusi:**
* **Pisahkan Mesin Simulasi ke `TThread` Khusus:** Buat kelas turunan `TThread` dengan *fixed timestep loop* (menggunakan `GetTickCount64` atau Windows API `QueryPerformanceCounter` untuk akurasi milidetik).
* **Hindari `Application.ProcessMessages`:** Jangan pernah menggunakan `Application.ProcessMessages` di dalam *loop* simulasi untuk "mencegah freeze". Cara ini sangat rentan menyebabkan bug *re-entrancy* (fungsi terpanggil ulang sebelum selesai) dan *stack overflow* saat pemain mengklik UI secara cepat.
* **Gunakan Pola *Snapshot* + `TCriticalSection`:** Hindari memanggil `TThread.Synchronize` di setiap *tick* simulasi karena akan memaksa *thread* simulasi berhenti menunggu UI selesai menggambar. Sebagai gantinya, simpan hasil kalkulasi ke sebuah *record* **State Snapshot** yang dilindungi `TCriticalSection`. *UI Thread* cukup membaca *snapshot* terbaru pada interval *render* terpisah (30 FPS). Untuk notifikasi diskrit (seperti alarm baru masuk ke Event Log), gunakan `TThread.Queue` yang bersifat non-blokir.



---

### 3. Risiko Sistem Audio

* **Risiko:**
Fungsi audio bawaan Windows seperti `PlaySound` (`MMSystem`) hanya mampu memutar satu berkas suara dalam satu waktu. Di game simulasi kilang, hal ini fatal karena bunyi klik tombol atau sirene alarm akan langsung memutus suara latar (*ambient*) deru mesin pompa dan tungku. Selain itu, API standar tidak mendukung pengaturan *pitch* atau volume secara *real-time*.
* **Solusi:**
* **Integrasikan `BASS.dll` (via unit `bass.pas`):** Ini adalah standar industri untuk proyek FPC/Delphi di Windows. `BASS` sangat ringan, mendukung *multi-channel mixing* (memutar suara *ambient* mesin secara *looping*, efek klik UI, dan beberapa alarm secara bersamaan tanpa saling memutus), serta memungkinkan modulasi *pitch/volume* dinamis (misalnya suara pompa makin melengking saat mengalami kavitasi). *(Catatan: `BASS` gratis untuk proyek non-komersial; untuk rilis komersial diperlukan lisensi).*
* **Alternatif Open-Source (`UOS` - United Open-libraries of Sound):** Jika menginginkan solusi bebas lisensi komersial yang dirancang khusus untuk FPC/Lazarus, gunakan `UOS` (membungkus *PortAudio* dan *SndFile*) yang juga mendukung *multi-player audio mixing* dan kontrol volume per kanal.



---

### 4. Risiko Input dan Handling Event

* **Risiko:**
Pada dasbor industri dengan banyak kontrol (slider katup, toggle pompa, klik unit di kanvas), mengandalkan event `OnClick` standar sering terasa kurang responsif atau memicu *double-trigger* saat pemain panik menangani kondisi darurat. Mengubah variabel simulasi secara langsung dari dalam *event handler* UI juga berisiko menimbulkan *race condition* dengan *thread* simulasi.
* **Solusi:**
* **Gunakan `OnMouseDown` / `OnMouseUp` untuk Interaksi Kritis:** Untuk memilih unit di kanvas `BGRABitmap` (*hit-testing*) atau tombol tekan tahan (*momentary switch*), gunakan `OnMouseDown` agar respons terasa instan tanpa menunggu tombol mouse dilepas.
* **Terapkan *Command Queue Pattern*:** *Event handler* UI (`OnClick`, `OnChange` pada `TTrackBar`) tidak boleh memodifikasi variabel fisika secara langsung. Setiap aksi pemain harus dibungkus menjadi objek perintah (misalnya: `cmdSetValveOpening(UnitID, Value)`) lalu dimasukkan ke dalam antrean perintah (*thread-safe queue*) yang akan dieksekusi secara berurutan oleh *thread* simulasi pada *tick* berikutnya.
* **State Management & Pengaman Input (*Debouncing*):** Terapkan *cooldown* singkat (150–250 ms) pada tombol *toggle* untuk mencegah klik ganda tak disengaja. Khusus untuk tombol **ESD (Emergency Shutdown)**, gunakan *state machine* dua langkah (misalnya: buka penutup pengaman dulu baru klik, atau tahan tombol selama 1,5 detik) agar tidak terpicu secara tidak sengaja.



---

### 5. Risiko Kompatibilitas Windows & Distribusi

* **Risiko:**
Layar modern Windows (laptop 1080p/4K) umumnya menggunakan *scaling* 125% hingga 200%; tanpa konfigurasi tepat, tampilan LCL dan kanvas `BGRABitmap` akan terlihat buram (*blurry*) atau teks saling tumpang tindih. Risiko lain adalah ketidakcocokan arsitektur (aplikasi 32-bit gagal memuat `bass.dll` 64-bit) serta gagalnya aplikasi berjalan di PC pengguna karena berkas aset/DLL tercecer atau jalur (*path*) relatif yang rusak.
* **Solusi:**
* **Konfigurasi High-DPI di Lazarus:** Masuk ke **Project Options → Application**, centang **Use LCL scaling (Hi-DPI)**, dan atur *DPI awareness* ke **on (True)** atau **Per Monitor (v2)**. Untuk gambar manual di `BGRABitmap` (ukuran font, ketebalan garis pipa, *hit-box*), selalu kalikan koordinat dengan fungsi bawaan LCL `Scale96ToForm()` agar proporsional di semua resolusi.
* **Standarisasi Target 64-bit (`x86_64-win64`):** Kompilasi penuh ke 64-bit di **Project Options → Config and Target** untuk kompatibilitas Windows 10/11 modern dan akses memori lega. Pastikan seluruh pustaka eksternal (`bass.dll` atau DLL `UOS`) yang disertakan di folder `.exe` juga merupakan versi **64-bit**.
* **Manajemen Aset & Distribusi:** Tanamkan aset kecil (ikon UI, sprite dasar, suara klik pendek) langsung ke dalam berkas `.exe` menggunakan **FPC Resource (`.rc` / `$R`)** agar tidak bisa terhapus pengguna. Untuk aset besar (audio *ambient*, file konfigurasi skenario), gunakan `ExtractFilePath(ParamStr(0))` untuk membaca jalur absolut relatif terhadap lokasi `.exe`, lalu kemas distribusi akhir menggunakan **Inno Setup** (installer) atau arsip ZIP portabel yang rapi.