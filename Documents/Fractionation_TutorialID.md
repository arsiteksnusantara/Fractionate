# FRACTIONATE: Refinery Operations — Panduan Lengkap Operator SCADA

Pukul 08:00 pagi. Lampu indikator di ruang kendali utama berkedip hijau, diiringi dengungan rendah ribuan barel minyak mentah yang mulai mengalir di balik dinding baja. Selamat datang di **FRACTIONATE: Refinery Operations**—hari ini, Anda resmi memegang kendali penuh sebagai *Lead Control Room Operator* untuk Unit Distilasi Atmosferik **ADU-101**.

Di hadapan Anda bukan sekadar denah pipa di layar monitor, melainkan jantung industri yang bernapas dalam suhu ratusan derajat dan tekanan tinggi. Setiap hari, aliran *crude oil* dari tangki bahan baku **T-101** dipanaskan melewati *heat exchanger* **E-101** dan tungku **F-101**, sebelum akhirnya dipisahkan di dalam menara **ADU-101** menjadi lima fraksi bernilai tinggi: **LPG, Nafta, Avtur, Solar (Diesel), hingga Residu**. Tugas Anda terdengar sederhana di atas kertas: jaga aliran tetap stabil, penuhi tenggat kontrak pengiriman klien, dan pastikan kilang mencetak profit.

Namun di dunia kilang minyak, ketenangan hanyalah jeda sebelum gangguan berikutnya. Sebuah *fouling* tipis di *pre-heater* perlahan menggerogoti efisiensi bahan bakar; aktuator katup yang aus bisa mendadak macet di tengah lonjakan aliran; atau badai eksternal dapat memangkas kapasitas listrik kilang dalam sekejap. Bahkan sensor yang Anda percaya pun bisa berbohong melalui *sensor drift*—memaksa Anda membaca ulang tanda-tanda visual di P&ID, memantau kobaran api *flare* **FL-01**, dan mencocokkannya dengan grafik telemetri sebelum mengambil keputusan.

Di ruang kendali ini, tidak ada ruang untuk panik, tetapi keraguan satu detik saja bisa memicu efek domino dari *overpressure* hingga ledakan fatal. Anda harus menyeimbangkan tiga pilar utama: **Profitabilitas**, **Integritas Peralatan**, dan **Kepatuhan HSE**. Jika situasi benar-benar di luar kendali, tombol **HOLD ESD** (*Emergency Shutdown*) selalu menunggu sebagai benteng terakhir untuk menyelamatkan nyawa dan fasilitas.

Tarik napas, pasang *headset* Anda, dan perhatikan papan SCADA di depan mata. Mari kita kenali setiap instrumen, cara membaca gejala kerusakan, dan langkah mitigasi cepat yang akan membedakan operator andal dari bencana industri.

---

## Daftar Isi

1. [Bab 1: Pengantar & Konsep Dasar](#bab-1-pengantar--konsep-dasar)
2. [Bab 2: Pengenalan Antarmuka SCADA](#bab-2-pengenalan-antarmuka-scada)
3. [Bab 3: Mengenal Peralatan & Unit Proses](#bab-3-mengenal-peralatan--unit-proses)
4. [Bab 4: Kendali Operasi Dasar & Navigasi](#bab-4-kendali-operasi-dasar--navigasi)
5. [Bab 5: Pemantauan Telemetri & Diagnosis Masalah](#bab-5-pemantauan-telemetri--diagnosis-masalah)
6. [Bab 6: Manajemen Kontrak & Ekonomi Kilang](#bab-6-manajemen-kontrak--ekonomi-kilang)
7. [Bab 7: Panduan Penanganan Gangguan (*Random Events*)](#bab-7-panduan-penanganan-gangguan-random-events)
8. [Bab 8: Prosedur Darurat & Kondisi Akhir Shift](#bab-8-prosedur-darurat--kondisi-akhir-shift)
9. [Bab 9: Manajemen Sesi, Audio, & Pengaturan Sistem](#bab-9-manajemen-sesi-audio--pengaturan-sistem)

---

## Bab 1: Pengantar & Konsep Dasar

Di balik layar monitor ruang kendali yang berpendar lembut, jutaan liter hidrokarbon bergerak tanpa henti melewati jaringan pipa bertekanan tinggi. Sebagai *Lead Control Room Operator* pada unit distilasi atmosferik **FRACTIONATE**, setiap derajat suhu yang Anda naikkan pada tungku maupun setiap persen bukaan katup yang Anda geser memiliki konsekuensi fisik langsung di lapangan. Minyak mentah tidak bernilai jual tinggi dalam bentuk aslinya; tugas Andalah mengubah aliran mentah tersebut menjadi lima produk energi murni tanpa membiarkan tekanan menara melampaui batas baja atau mengorbankan keselamatan lingkungan sekitar.

### 1.1 Latar Belakang & Peran Operator Ruang Kendali

**FRACTIONATE: Refinery Operations** menempatkan Anda di kursi kendali sistem SCADA (*Supervisory Control and Data Acquisition*) sebuah kilang distilasi atmosferik. Berbeda dengan sekadar memantau grafik statis, simulasi ini menuntut pengambilan keputusan aktif secara *real-time* untuk menjaga keseimbangan massa dan energi termal di seluruh unit proses.

Dalam satu *shift* operasi, tanggung jawab utama Anda meliputi:
* **Menjaga Stabilitas Proses:** Mengatur suhu pemanasan dan laju alir fluida agar proses fraksinasi berjalan kontinu tanpa *overpressure* maupun kekurangan pasokan.
* **Memenuhi Kontrak Komersial:** Memastikan tangki produk terisi sesuai target volume dan tingkat kemurnian (*Spec Purity*) sebelum batas waktu kontrak berakhir.
* **Merespons Anomali & Gangguan:** Mendeteksi gejala keausan peralatan atau gangguan eksternal sejak dini melalui telemetri, lalu mengeksekusi tindakan mitigasi sebelum terjadi efek domino yang melumpuhkan kilang.

### 1.2 Tiga Pilar Utama: Profitabilitas, Integritas Peralatan, dan Kepatuhan HSE

Keberhasilan Anda memimpin ruang kendali diukur dari kemampuan menyeimbangkan tiga pilar operasional yang saling tarik-menarik. Mengabaikan salah satu pilar demi mengejar pilar lainnya akan berujung pada penghentian operasi (*Game Over*):

* **Profitabilitas (*Cash Reserve* & Kontrak):** Kas kilang bertambah dari penyelesaian kontrak pengiriman produk, namun terus tergerus oleh biaya bahan bakar tungku (*fuel cost*), konsumsi listrik, serta biaya pengiriman tim perbaikan (*maintenance*). Jika defisit kas melampaui batas kredit, operasional dinyatakan bangkrut.
* **Integritas Peralatan (*Equipment Health*):** Seluruh unit mekanis memiliki indikator kesehatan (`0%–100%`). Mengoperasikan peralatan di luar batas desain—seperti memaksa suhu tungku mendekati titik *coking* atau membiarkan pompa mengalami kavitasi—mempercepat kerusakan komponen. Jika tekanan di dalam kolom utama `ADU-101` melonjak melewati batas desainnya, akan terjadi kegagalan katastropik (*vessel rupture* / ledakan).
* **Kepatuhan HSE (*Health, Safety, & Environment*):** Indeks keselamatan kerja dan perlindungan lingkungan (`0%–100%`). Kebocoran segel pipa bertekanan tinggi maupun pembakaran gas berlebih secara terus-menerus di menara *flare* akan menurunkan skor HSE setiap detik. Jika indeks jatuh di bawah ambang regulasi, otoritas akan mencabut izin operasi kilang (*regulatory shutdown*).

### 1.3 Alur Proses Distilasi Atmosferik (Crude Oil ke 5 Fraksi Produk)

Secara visual pada kanvas P&ID, aliran proses kilang dibagi menjadi lima zona berurutan dari kiri ke kanan, memisahkan minyak mentah berdasarkan perbedaan titik didih tiap fraksinya:

1. **Zona Feedstock (`T-101`):** Minyak mentah (*Crude Oil*) ditampung pada suhu sekitar 42°C dengan karakteristik kualitas tertentu (derajat °API dan kadar sulfur) sebelum dialirkan menuju unit pemanas.
2. **Zona Preheat & Furnace (`E-101` & `F-101`):** Minyak mentah melewati *Heat Exchanger* `E-101` untuk pemanasan awal (~165°C) demi efisiensi energi, lalu masuk ke dalam tungku pembakaran `F-101` untuk dipanaskan hingga suhu target penguapan (~345°C).
3. **Zona Distillation & Overhead (`ADU-101`, `C-101`, `FL-01`):** Campuran uap dan cairan panas memasuki menara distilasi atmosferik `ADU-101` (~2,8 bar) dan terpisah di sepanjang *tray* fraksinasi. Uap fraksi paling ringan di puncak menara didinginkan oleh *Condenser* `C-101` (~65°C), sedangkan gas berlebih dibuang secara aman melalui *Flare Stack* `FL-01`.
4. **Zona Valves & Pumps (`V-101`, `P-101A`, `P-102`, `V-103`, `P-103`):** Rangkaian katup kendali dan pompa transfer mengatur laju penyaluran tiap potongan fraksi dari menara distilasi menuju tangki penyimpanan hilir.
5. **Zona Product Storage (`T-201` hingga `T-205`):** Lima fraksi produk akhir ditampung pada tangki terpisah sesuai urutan titik didih dari yang paling ringan di atas hingga terberat di bawah:
   * **`T-201` (LPG):** Gas petroleum cair dari puncak kondensor.
   * **`T-202` (Naphtha):** Fraksi ringan bahan baku bensin dan petrokimia.
   * **`T-203` (Avtur):** Fraksi menengah untuk bahan bakar penerbangan.
   * **`T-204` (Diesel):** Fraksi solar untuk bahan bakar mesin diesel.
   * **`T-205` (Residue):** Fraksi berat dari dasar menara distilasi.

### FAQ — Bab 1

**1. Apakah menaikkan suhu tungku `F-101` setinggi mungkin akan mempercepat produksi?**
Tidak. Menaikkan suhu melebihi batas optimal memang meningkatkan penguapan awal, tetapi memicu terbentuknya kerak karbon (*furnace coking*) pada pipa tungku, melonjakkan biaya bahan bakar, merusak kemurnian fraksi ringan akibat ikut menguapnya fraksi berat, serta meningkatkan risiko *overpressure* pada kolom `ADU-101`.

**2. Mengapa skor HSE bisa turun padahal tidak ada unit yang meledak?**
Skor HSE tidak hanya turun saat insiden besar, tetapi juga berkurang secara bertahap setiap kali terjadi kebocoran pipa atau ketika laju pembakaran gas di menara `FL-01` melampaui batas peringatan lingkungan (> 2,5 ton/jam) akibat tekanan puncak kolom yang terlalu tinggi.

**3. Apa yang terjadi jika salah satu tangki produk (`T-201` s.d. `T-205`) penuh hingga 100%?**
Tangki yang penuh akan menimbulkan tekanan balik (*backpressure*) ke jalur pipa dan menara distilasi `ADU-101`. Kondisi ini dapat memaksa katup pelepas tekanan membuang gas ke *flare* atau memicu gangguan aliran pada seluruh sistem.

**4. Bolehkah simulasi dijeda (*Pause*) saat saya sedang mempelajari kondisi unit?**
Boleh. Anda dapat menjeda simulasi kapan saja untuk membaca data di *Unit Inspector*, memeriksa grafik telemetri, atau menyusun langkah perbaikan tanpa khawatir waktu kontrak berjalan terus.

---

## Bab 2: Pengenalan Antarmuka SCADA

Saat Anda duduk di kursi kendali utama, seluruh denyut operasi kilang terhampar dalam satu layar terpadu berlatar gelap yang dirancang untuk mengurangi kelelahan mata selama *shift* panjang. Setiap sudut layar memiliki fungsi spesifik: bagian atas menyajikan ringkasan kinerja dan kendali waktu, bagian tengah menampilkan peta aliran proses secara langsung, panel kanan bertindak sebagai meja kendali peralatan, sementara bagian bawah merekam jejak tren fisika dan catatan peristiwa. Memahami tata letak kokpit SCADA ini adalah langkah pertama agar Anda dapat membaca kondisi kilang hanya dalam sekilas pandang.

### 2.1 Baris Header (KPI Kas, Throughput, Skor HSE, Status Kontrak, & Kontrol Waktu)

Baris *Header* membentang di bagian paling atas jendela aplikasi dan selalu terlihat dalam kondisi apa pun. Area ini terbagi menjadi kelompok indikator status di sisi kiri serta deretan tombol kendali sistem di sisi kanan:

* **Identitas & Waktu Simulasi:** Menampilkan judul sistem (`FRACTIONATE SCADA`), hari operasi berjalan, serta jam simulasi 24 jam (`DAY 1 | 08:23:48`).
* **Pil Status Alarm Global:** Indikator berwarna di sebelah jam simulasi yang merangkum kondisi darurat kilang secara keseluruhan (`NOMINAL` hijau, `WARNING` kuning/jingga, `CRITICAL` merah, atau `ESD` saat penghentian darurat aktif).
* **KPI Kas (`CASH RESERVE`):** Menampilkan saldo kas kilang saat ini beserta laju arus kas bersih per jam di bawahnya.
* **KPI Produksi (`THROUGHPUT`):** Menampilkan total laju produksi kilang dalam barel per hari (`BPD`) serta persentase beban daya listrik (`PWR 100%`) terhadap kapasitas generator yang tersedia.
* **KPI Keselamatan (`HSE SCORE`):** Menampilkan indeks kepatuhan keselamatan dan lingkungan (`0%–100%`) dalam warna hijau selama berada pada zona aman.
* **Status Kontrak (`ACTIVE CONTRACT`):** Menampilkan kode kontrak aktif, jenis produk target, dan progres pengiriman, atau berubah menjadi `ALL CONTRACTS COMPLETE` (*Free Operation Mode*) apabila seluruh kontrak telah terpenuhi.
* **Kontrol Kecepatan Simulasi:** Empat tombol berurutan untuk menjeda (`||`) atau mempercepat laju waktu simulasi ke tingkat normal (`1x`), dua kali lipat (`2x`), hingga empat kali lipat (`4x`).
* **Tombol Mode Visual (`NORM`, `THERM`, `PRESS`):** Mengganti lapisan tampilan kanvas P&ID antara mode standar, peta suhu (*Thermal*), dan peta tekanan (*Pressure*).
* **Tombol Sesi & Utilitas (`SAVE`, `LOAD`, `SFX`, `CFG`):** Digunakan untuk menyimpan sesi (*QuickSave*), memuat sesi (*QuickLoad*), membisukan/mengaktifkan efek suara dan alarm, serta membuka opsi tampilan (*Anti-Aliasing* dan *Perf HUD*).
* **Tombol Darurat (`HOLD ESD`):** Tombol merah di sudut kanan atas untuk memicu *Emergency Shutdown*; dilengkapi pengaman tahan-tekan (*hold-to-confirm*) selama 1,5 detik agar tidak tertekan secara tidak sengaja.

### 2.2 Kanvas P&ID Interaktif & Indikator Visual

Bagian tengah layar merupakan kanvas *Piping and Instrumentation Diagram* (P&ID) yang dirender pada 30 FPS tanpa kedipan (*zero-flicker*). Kanvas ini memvisualisasikan seluruh peralatan dan jaringan pipa dalam lima zona proses dari kiri ke kanan, lengkap dengan indikator langsung di atas tiap komponen:

* **Animasi Aliran Fluida:** Garis-garis putus bergerak di dalam pipa menunjukkan arah dan kecepatan aliran fluida yang diwarnai sesuai jenis fraksi produk (cokelat untuk *Crude Oil* dan *Residue*, biru muda untuk *LPG* dan *Avtur*, ungu untuk *Naphtha*, serta kuning keemasan untuk *Diesel*).
* **Visualisasi Level Tangki:** Tangki bahan baku (`T-101`) dan tangki produk (`T-201` s.d. `T-205`) menampilkan tinggi cairan beserta angka persentase kapasitas di bagian tengah badan tangki.
* **Animasi Dinamis Unit Proses:** Tungku `F-101` menampilkan kobaran api pembakaran dan kepulan asap cerobong, kondensor `C-101` memutar kipas pendinginnya, dan menara `FL-01` menampilkan nyala api pembakaran gas buang sesuai beban *flare* saat ini.
* **Pembacaan Sensor & Status LED:** Angka suhu (`°C`), tekanan (`bar`), dan persentase bukaan katup ditampilkan langsung di dekat unit terkait, disertai titik lampu indikator kecil (hijau untuk normal, kuning untuk peringatan, merah untuk kritis) di sudut unit.
* **Sorotan Seleksi (*Selection Box*):** Mengklik salah satu unit di kanvas akan memunculkan bingkai sorotan di sekeliling unit tersebut dan langsung menyinkronkan data ke *Unit Inspector* maupun grafik telemetri.

### 2.3 Panel Kanan: Unit Inspector & Kendali Operator

Panel kanan berfungsi sebagai pusat informasi terperinci sekaligus panel kendali tangan operator. Lebar panel ini dapat disesuaikan dengan menggeser garis pembatas (*splitter*) vertikal di sisi kirinya, dan tampilannya otomatis berubah mengikuti status seleksi Anda:

* **Mode Ringkasan Kilang (*Plant Overview*):** Aktif saat tidak ada unit yang dipilih (atau saat menekan `Esc`). Mode ini menampilkan rata-rata integritas seluruh peralatan (`AVERAGE FLEET INTEGRITY`), bilah progres kontrak aktif, empat kartu ringkasan KPI (*Total Throughput*, *Electrical Load*, *HSE Compliance*, dan *Units Online*), serta daftar insiden yang sedang berlangsung.
* **Mode Inspeksi Unit (*Selected Equipment*):** Aktif begitu Anda mengklik salah satu unit pada kanvas P&ID. Bagian atas menampilkan kode unit, nama peralatan, jenis aliran produk, dan pil status operasi (`ONLINE`, `WARNING`, `CRITICAL`, `MAINT`, `OFFLINE`, atau `ESD`).
* **Bilah Integritas & Kapasitas:** Menampilkan persentase kesehatan mekanis unit (`EQUIPMENT INTEGRITY`) serta bilah tambahan khusus kapasitas cairan (`STORAGE LEVEL`) apabila unit yang dipilih berupa tangki.
* **Grid Telemetri 2×2:** Empat kartu angka *real-time* yang menampilkan suhu (`TEMPERATURE`), tekanan (`PRESSURE`), laju alir (`FLOW RATE`), serta satu metrik khusus sesuai jenis peralatan.
* **Spanduk Diagnosis Gangguan:** Muncul otomatis dengan latar merah atau kuning apabila unit mengalami masalah aktif seperti kebocoran pipa, aktuator macet, kavitasi pompa, penyimpangan sensor, atau sedang menjalani perawatan.
* **Panel Geser Setpoint (*Setpoint Control*):** Muncul khusus ketika Anda memilih tungku (`F-101`) atau katup kendali (`V-101`, `V-103`), menyediakan tombol `-` / `+` dan penggeser (*slider*) untuk mengatur target suhu atau persentase bukaan katup.
* **Tombol Aksi Operator (2×2):** Menyediakan kendali cepat untuk menghidupkan/mematikan unit (`STOP UNIT` / `START UNIT`), mengaktifkan pompa/pendingin cadangan (`BACKUP PUMP`), mengirim tim perbaikan (`REPAIR`), serta mengkalibrasi ulang sensor (`CALIBRATE`).
* **Kartu Insiden Aktif (`ACTIVE PLANT INCIDENTS`):** Terletak di bagian paling bawah panel kanan untuk memantau daftar gangguan aktif beserta sisa durasi kejadian dalam menit.

### 2.4 Panel Bawah Kiri: Grafik Telemetri Real-Time (TAChart)

Di sudut kiri bawah terdapat panel `TELEMETRY TREND` yang menampilkan grafik riwayat pembacaan sensor selama 10 menit terakhir (`-10m` hingga `0m`) menggunakan *ring buffer* berkapasitas tetap agar pemantauan jangka panjang tetap ringan.

* **Pemilihan Parameter Grafik:** Empat tombol di bagian atas panel memungkinkan Anda mengganti kurva yang ditampilkan: `TEMP` (suhu dalam `°C`), `PRESS` (tekanan dalam `bar`), `FLOW` (laju alir dalam `BPD`), serta `ALL %` untuk menumpuk ketiga parameter sekaligus dalam skala persentase ternormalisasi (`0%–100%`).
* **Sinkronisasi Unit:** Grafik otomatis mengikuti unit yang sedang Anda pilih pada kanvas P&ID (secara bawaan menampilkan kolom utama `ADU-101`).

### 2.5 Panel Bawah Kanan: Konsol Event Log & Filter Alarm

Bersebelahan dengan grafik telemetri, panel `EVENT LOG` mencatat seluruh aktivitas operasional, perubahan status peralatan, penyimpanan otomatis, dan kemunculan gangguan secara kronologis:

* **Format Baris Log:** Setiap entri memuat stempel waktu simulasi (`HH:MM:SS`), label tingkat keparahan berwarna (`INFO`, `OK`, `ALRT`, `CRIT`), serta deskripsi singkat peristiwa.
* **Filter & Kontrol Tampilan:** Tombol `ALL` menampilkan seluruh catatan, `ALRT` menyaring peringatan dan alarm kritis, dan `CRIT` hanya menampilkan kondisi darurat. Tombol `AUTO` mengunci guliran otomatis ke baris terbaru, sedangkan `CLR` membersihkan tampilan konsol sementara.
* **Navigasi Cepat ke Unit Bermasalah:** Mengklik baris log yang mencantumkan kode unit akan langsung menyorot unit tersebut di kanvas P&ID dan membuka panel kendalinya di *Unit Inspector*.

### FAQ — Bab 2

**1. Bagaimana cara mengembalikan Panel Kanan ke tampilan Ringkasan Kilang (*Plant Overview*) setelah memilih sebuah unit?**
Tekan tombol **`Esc`** pada keyboard atau klik area kosong pada latar grid kanvas P&ID. *Unit Inspector* akan langsung kembali menampilkan status keseluruhan kilang dan progres kontrak aktif.

**2. Mengapa label nama unit di header `TELEMETRY TREND` terkadang terpotong saat ukuran jendela diperkecil?**
Lebar panel telemetri dan konsol *Event Log* dibagi oleh garis pembatas (*splitter*) vertikal di tengah bagian bawah. Anda dapat menggeser garis pembatas tersebut ke kanan atau memperlebar jendela aplikasi agar ruang baca grafik telemetri menjadi lebih luas.

**3. Kapan sebaiknya saya menggunakan tombol `ALL %` pada grafik telemetri?**
Gunakan mode `ALL %` ketika Anda ingin melihat hubungan sebab-akibat antarvariabel secara bersamaan—misalnya memantau apakah kenaikan suhu (`TEMP`) pada `ADU-101` langsung diikuti oleh lonjakan tekanan (`PRESS`) dan perubahan laju alir (`FLOW`) dalam satu tampilan grafik.

**4. Mengapa mengklik tombol `HOLD ESD` sekali saja tidak langsung menghentikan kilang?**
Tombol `HOLD ESD` dirancang dengan mekanisme *hold-to-confirm* (tahan selama 1,5 detik) untuk mencegah penghentian darurat akibat salah klik saat situasi panik. Anda harus menahan klik mouse hingga bilah progres pada tombol terisi penuh.

---

## Bab 3: Mengenal Peralatan & Unit Proses

Di atas kanvas P&ID **FRACTIONATE**, enam belas unit peralatan saling terhubung membentuk satu rantai termodinamika yang utuh. Setiap tangki, penukar panas, tungku, pompa, hingga katup kendali memiliki karakter fisik, batas aman tekanan, serta parameter kendali yang berbeda-beda. Memahami fungsi dan titik lemah masing-masing unit akan membantu Anda mengambil tindakan yang tepat—bukan sekadar menebak—ketika salah satu indikator di ruang kendali mulai berkedip kuning atau merah.

### 3.1 Zona Feedstock: Tangki Minyak Mentah (`T-101`)

* **`T-101` (Crude Oil Feedstock Tank):** Tangki silinder berkapasitas besar yang beroperasi pada suhu ruang sekitar 42°C dan tekanan atmosferik (~1,0 bar), dengan ketinggian isi awal sekitar 72%.
* **Parameter Kualitas Bahan Baku:** Saat diklik pada *Unit Inspector*, tangki ini menampilkan nilai derajat **°API Gravity** (tingkat keringanan minyak mentah) dan kadar **%wt Sulfur** sebagai acuan komposisi umpan yang sedang masuk ke kilang.
* **Batas Kritis Operasi:** Jaga level cairan `T-101` agar tidak turun di bawah 10%, karena pasokan hisap yang terlalu rendah dapat memicu kavitasi pada pompa umpan dan mengganggu kestabilan aliran ke seluruh unit hilir.

### 3.2 Zona Preheat & Furnace: Heat Exchanger (`E-101`) & Tungku (`F-101`)

* **`E-101` (Crude Preheat Heat Exchanger):** Penukar panas tipe *shell-and-tube* yang memanfaatkan panas proses untuk menghangatkan aliran *crude oil* dari 42°C menjadi sekitar 165°C pada tekanan ~3,2 bar sebelum memasuki tungku. Efisiensi perpindahan panasnya (`THERMAL EFF.`) dapat tergerus oleh kerak *fouling* seiring lamanya waktu operasi.
* **`F-101` (Main Crude Fired Furnace):** Tungku pembakaran berbahan bakar gas yang memanaskan minyak mentah dari ~165°C hingga mencapai suhu target penguapan sekitar 345°C pada tekanan ~3,5 bar.
* **Kendali Operator pada `F-101`:** Anda dapat mengatur **Target Suhu Tungku (°C)** melalui *slider* atau tombol `-`/`+` di *Unit Inspector*, serta menyalakan atau mematikan unit melalui tombol daya. Hindari memaksa suhu tungku mendekati batas atas saat laju alir rendah agar tidak memicu endapan karbon (*furnace coking*) pada pipa pemanas.

### 3.3 Zona Distilasi & Overhead: Kolom (`ADU-101`), Kondensor (`C-101`), & Flare (`FL-01`)

* **`ADU-101` (Atmospheric Distillation Column):** Menara fraksinasi utama yang beroperasi pada suhu ~345°C dan tekanan ~2,8 bar dengan laju umpan sekitar 12.450 BPH. *Unit Inspector* menampilkan kemurnian potongan fraksi (`CUT QUALITY`) serta beda tekanan antar-*tray* (`dP` dalam bar). Lonjakan tekanan melewati batas desain dapat menyebabkan pecahnya bejana (*vessel rupture*).
* **`C-101` (Overhead Condenser):** Unit pendingin udara di puncak menara yang mengembunkan uap fraksi teringan menjadi cairan pada suhu sekitar 65°C dan tekanan ~2,6 bar. Unit ini dilengkapi jalur sirkulasi cadangan (`BACKUP PUMP` / *Cooling Loop*) yang dapat diaktifkan jika suhu puncak menara melonjak.
* **`FL-01` (Safety Flare Stack):** Cerobong pembakaran darurat yang membakar kelebihan gas hidrokarbon yang dilepaskan oleh katup pengaman tekanan (~450°C, ~1,1 bar). Tinggi nyala api pada kanvas mencerminkan laju pembakaran gas (`FLARE BURN` dalam ton/jam); laju buang di atas 2,5 ton/jam akan memicu peringatan dan menurunkan skor HSE.

### 3.4 Zona Katup & Pompa (`V-101`, `V-103`, `P-101A`, `P-102`, `P-103`)

* **`V-101` (LPG Overhead Control Valve):** Katup kendali di jalur keluaran kondensor `C-101` menuju tangki LPG (`T-201`), beroperasi pada bukaan awal sekitar 55% (~2,5 bar, ~1.730 BPH).
* **`P-101A` (Naphtha Transfer Pump):** Pompa sentrifugal yang menyalurkan fraksi Nafta menuju tangki `T-202` (~110°C, ~3,1 bar, ~2.400 BPH). Dilengkapi unit pompa cadangan (`BACKUP PUMP`).
* **`P-102` (Avtur Transfer Pump):** Pompa penyalur fraksi menengah Avtur menuju tangki `T-203` (~180°C, ~3,0 bar, ~2.650 BPH).
* **`V-103` (Diesel Draw-Off Control Valve):** Katup kendali yang mengatur laju aliran fraksi Solar menuju tangki `T-204` dengan bukaan awal sekitar 42% (~2,9 bar, ~3.200 BPH).
* **`P-103` (Residue Bottoms Pump):** Pompa bertekanan tinggi di jalur dasar menara yang memindahkan fraksi berat Residu bersuhu ~340°C (~3,4 bar, ~2.350 BPH) menuju tangki `T-205`.

### 3.5 Zona Penyimpanan Produk (`T-201` LPG hingga `T-205` Residu)

* **`T-201` (LPG Storage Tank):** Menampung fraksi paling ringan pada suhu ~45°C dan tekanan tinggi ~4,2 bar agar tetap berfase cair, dengan level awal sekitar 38%–39%.
* **`T-202` (Naphtha Storage Tank):** Menampung fraksi Nafta pada suhu ~55°C dan tekanan ~1,0 bar, dengan level awal sekitar 52%–53%.
* **`T-203` (Avtur Storage Tank):** Menampung bahan bakar pesawat Avtur pada suhu ~60°C dan tekanan ~1,0 bar, dengan level awal sekitar 71%.
* **`T-204` (Diesel Storage Tank):** Menampung fraksi Solar pada suhu ~65°C dan tekanan ~1,0 bar, dengan level awal sekitar 82%.
* **`T-205` (Residue Storage Tank):** Menampung fraksi terberat Residu pada suhu ~95°C dan tekanan ~1,0 bar, dengan level awal sekitar 44%.

### FAQ — Bab 3

**1. Mengapa jalur LPG (`V-101`) dan Diesel (`V-103`) menggunakan katup kendali, sedangkan Naphtha, Avtur, dan Residue menggunakan pompa?**
Pada jalur produk tertentu, perbedaan tekanan operasi menara `ADU-101` sudah cukup mendorong aliran sehingga pengaturannya dilakukan dengan mencekik atau membuka katup (`V-101` dan `V-103` melalui *slider* 0%–100%), sedangkan jalur lainnya membutuhkan dorongan pompa transfer (`P-101A`, `P-102`, `P-103`) agar fluida mengalir stabil ke tangki penyimpanan.

**2. Mengapa tangki `T-201` (LPG) memiliki tekanan operasi jauh lebih tinggi (~4,2 bar) dibandingkan tangki produk lainnya (~1,0 bar)?**
LPG terdiri atas hidrokarbon rantai sangat pendek yang mudah menguap pada suhu ruang, sehingga tangki penyimpanannya harus bertekanan lebih tinggi (~4,2 bar) untuk mempertahankan LPG tetap dalam fase cair.

**3. Apa arti indikator `dP` pada kartu telemetri menara `ADU-101`?**
`dP` adalah selisih tekanan (*differential pressure*) antara bagian bawah dan puncak menara distilasi. Jika nilai `dP` melonjak drastis disertai kenaikan tekanan puncak, itu menandakan beban uap di dalam menara terlalu tinggi dan berisiko mendorong gas berlebih ke *flare* `FL-01`.

**4. Unit mana saja yang memiliki sistem cadangan (`BACKUP PUMP`) di panel inspektor?**
Tombol `BACKUP PUMP` tersedia pada unit yang dilengkapi sistem redundansi—seperti pompa transfer utama dan sistem pendingin kondensor `C-101`—sehingga Anda dapat menjaga aliran atau pendinginan tetap berjalan selagi unit utama mengalami gangguan.

---

## Bab 4: Kendali Operasi Dasar & Navigasi

Mengamati layar SCADA hanyalah separuh dari tugas seorang operator; separuh lainnya adalah mengintervensi proses pada saat yang tepat dengan presisi tinggi. Di ruang kendali **FRACTIONATE**, setiap perintah yang Anda kirimkan dikirim secara asinkron ke mesin simulasi melalui antrean perintah aman sehingga tidak pernah memicu konflik data meski kilang sedang beroperasi pada kecepatan maksimum.

### 4.1 Memilih Unit & Membaca Status Integritas

* **Cara Memilih Unit:**
  * Klik langsung pada simbol peralatan mana pun di kanvas P&ID untuk memunculkan bingkai sorotan seleksi.
  * Klik baris catatan pada konsol **Event Log** yang menyebut kode unit tertentu untuk langsung melompat dan menyorot unit tersebut.
  * Tekan tombol **`Tab`** pada keyboard untuk berpindah seleksi secara berurutan, atau tekan **`Esc`** (atau klik area kosong kanvas) untuk kembali ke mode *Plant Overview*.
* **Membaca Status & Integritas Peralatan:**
  * **Pil Status Operasi:** Menunjukkan kondisi aktual unit (`ONLINE`, `WARNING`, `CRITICAL`, `MAINT`, `OFFLINE`, atau `ESD`).
  * **Bilah Integritas (`EQUIPMENT INTEGRITY`):** Menampilkan persentase kesehatan mekanis (`0%–100%`) dengan kode warna hijau, kuning, hingga merah.
  * **Spanduk Diagnosis:** Muncul di tengah panel kanan apabila unit mengalami gangguan aktif lengkap dengan saran tindakan pemulihan.

### 4.2 Mengatur Setpoint Suhu Tungku (`F-101`) dan Bukaan Katup

Hanya unit dengan aktuator variabel—yakni tungku **`F-101`** dan katup kendali (**`V-101`**, **`V-103`**)—yang menampilkan kartu **Setpoint Control** di *Unit Inspector*:

* **Target Suhu Tungku (`F-101`):** Geser *slider* untuk mengubah target suhu per **1°C**, atau klik tombol **`-`** dan **`+`** untuk langkah cepat per **5°C**.
* **Bukaan Katup Kendali (`V-101` & `V-103`):** Rentang **0%** hingga **100%**, dengan *slider* per **1%** dan tombol **`-`** / **`+`** per **5%**.
* **Kondisi Penguncian Setpoint:** *Slider* dan tombol langkah otomatis nonaktif apabila unit sedang menjalani perawatan (`MAINT`), mengalami *Valve Stuck*, atau saat status darurat **ESD** aktif.

### 4.3 Menggunakan Tombol Aksi: Start/Stop, Backup Pump, Maintenance, & Calibrate

* **`STOP UNIT` / `START UNIT`:** Mematikan atau menyalakan kembali unit proses aktif (`F-101`, `E-101`, `C-101`, `P-101A`, `P-102`, `P-103`).
* **`BACKUP PUMP` (`BACKUP: ON`):** Mengaktifkan jalur pompa atau sirkulasi pendingin cadangan pada unit yang memiliki redundansi.
* **`REPAIR ($XXK)` (`MAINTENANCE`):** Mengirim tim teknisi lapangan untuk memulihkan integritas mekanis, menghentikan kebocoran pipa, maupun membebaskan aktuator katup yang macet.
* **`CALIBRATE`:** Melakukan kalibrasi ulang instrumen sensor pada unit terpilih untuk mengatasi *Sensor Drift*.

### 4.4 Mengatur Kecepatan Simulasi (`Pause`, `1x`, `2x`, `4x`)

* **`||` (Pause):** Menghentikan sementara laju waktu simulasi sambil tetap mengizinkan pembacaan data dan pengiriman perintah.
* **`1x` (Normal):** Kecepatan standar untuk pemantauan dan penanganan gangguan kritis.
* **`2x` (Cepat):** Mempercepat waktu dua kali lipat.
* **`4x` (Maksimum):** Mempercepat waktu empat kali lipat saat seluruh parameter kilang stabil.

### 4.5 Menggunakan Mode Overlay Visual (`NORM`, `THERM`, `PRESS`)

* **`NORM`:** Tampilan standar P&ID dengan warna aliran sesuai jenis produk.
* **`THERM`:** Peta distribusi panas untuk mendeteksi *hotspot* pada `F-101` atau penurunan efisiensi `E-101`.
* **`PRESS`:** Peta distribusi tekanan untuk mengenali *backpressure* atau lonjakan tekanan puncak di `ADU-101`.

### 4.6 Daftar Pintasan Keyboard (*Shortcuts*)

| Tombol / Pintasan | Fungsi Kendali |
| --- | --- |
| **`Tab`** | Berpindah seleksi ke unit peralatan berikutnya secara berurutan |
| **`Esc`** | Membatalkan seleksi unit dan kembali ke tampilan *Plant Overview* |
| **`Spasi` (`Space`)** | Menjeda (*Pause*) atau melanjutkan (*Resume*) simulasi |
| **`1`**, **`2`**, **`4`** | Mengatur kecepatan simulasi langsung ke `1x`, `2x`, atau `4x` |
| **`N`** | Mengaktifkan tampilan kanvas standar (`NORM`) |
| **`T`** | Mengaktifkan tampilan peta suhu (`THERM`) |
| **`P`** | Mengaktifkan tampilan peta tekanan (`PRESS`) |
| **`M`** | Membisukan (*Mute*) atau mengaktifkan kembali audio & efek suara (`SFX`) |
| **`F3`** | Menampilkan atau menyembunyikan indikator performa rendering (*Perf HUD*) |

### FAQ — Bab 4

**1. Mengapa *slider* pada katup `V-101` atau `V-103` tiba-tiba tidak bisa digeser padahal simulasi tidak dijeda?**
Kemungkinan besar katup tersebut sedang mengalami gangguan **Aktuator Katup Macet (*Valve Stuck*)**. Periksa spanduk peringatan di *Unit Inspector* dan klik tombol **`REPAIR`** untuk mengirim teknisi membuka kunci aktuator.

**2. Apakah tombol `STOP UNIT` tersedia untuk semua peralatan di kanvas P&ID?**
Tidak. Tombol `STOP UNIT` / `START UNIT` hanya aktif pada peralatan bertenaga mesin atau pembakaran (`F-101`, `E-101`, `C-101`, `P-101A`, `P-102`, `P-103`).

**3. Kapan sebaiknya saya mengaktifkan tombol `CALIBRATE`?**
Aktifkan `CALIBRATE` segera setelah Anda melihat perbedaan antara angka pembacaan sensor pada satu unit dengan kondisi unit sebelum/sesudahnya atau indikator visual di kanvas.

**4. Apakah mengubah kecepatan ke `4x` membuat sistem lebih rawan mengalami insiden?**
Perhitungan fisika berjalan menggunakan *fixed timestep* yang konsisten di semua kecepatan. Namun pada mode `4x`, waktu reaksi Anda terhadap peringatan awal menjadi seperempat lebih singkat—segera tekan `Spasi` atau kembali ke `1x` begitu muncul peringatan.

---

## Bab 5: Pemantauan Telemetri & Diagnosis Masalah

Di ruang kendali kilang, gangguan besar hampir tidak pernah datang tanpa tanda peringatan. Sebelum tekanan menara menembus zona merah atau pompa utama kehilangan daya hisap, setiap anomali proses lebih dulu meninggalkan jejak pada lekukan grafik telemetri, stempel waktu catatan log, serta perubahan fisik di kanvas P&ID.

### 5.1 Membaca Grafik Suhu, Tekanan, Laju Alir, dan Mode Normalisasi (`ALL %`)

Panel **`TELEMETRY TREND`** di sudut kiri bawah merekam riwayat pembacaan sensor unit terpilih selama 10 menit terakhir (`-10m` hingga `0m`):

* **`TEMP` (`°C`):** Penurunan landai pada `E-101` menandakan *fouling*; lonjakan tajam pada `C-101` menandakan kegagalan pendinginan.
* **`PRESS` (`bar`):** Kurva yang merangkak naik pada `ADU-101` memperingatkan penumpukan uap atau *backpressure*.
* **`FLOW` (`BPD`):** Osilasi naik-turun tajam merupakan ciri khas kavitasi pompa; garis nol menandakan aliran terhenti.
* **`ALL %` (`0%–100%`):** Menumpuk ketiga kurva dalam satu skala persentase untuk melihat korelasi sebab-akibat antarvariabel.
* **Deteksi *Flatline*:** Grafik yang membeku lurus sempurna sementara unit tetangga berfluktuasi menandakan *Sensor Drift*.

### 5.2 Memfilter & Menelusuri Peringatan pada Event Log

* **`ALL`:** Menampilkan seluruh catatan aktivitas (`INFO`, `OK`, `ALRT`, `CRIT`).
* **`ALRT`:** Menyaring hanya pesan peringatan dan alarm kritis.
* **`CRIT`:** Mengisolasi hanya kejadian tingkat bahaya tertinggi.
* **`AUTO`:** Mengunci guliran otomatis ke baris paling baru.
* **`CLR`:** Membersihkan tampilan konsol sementara.
* **Klik-untuk-Inspeksi:** Mengklik baris log yang mencantumkan kode unit otomatis menyorot unit tersebut di kanvas P&ID dan membuka *Unit Inspector*-nya.

### 5.3 Deteksi Dini Gejala Visual (Api Flare, Asap, Level Tangki, & Warna Pipa)

* **Tinggi Kobaran Api Flare (`FL-01`):** Lidah api yang menjulang tinggi menunjukkan pelepasan gas berlebih (> 2,5 ton/jam) akibat tekanan puncak `ADU-101` yang terlalu tinggi.
* **Partikel Asap & Kabut Hidrokarbon:** Kepulan asap di segmen pipa menandakan kebocoran segel bertekanan tinggi; berhentinya putaran kipas `C-101` menandakan hilangnya daya pendinginan.
* **Ketinggian Cairan Tangki:** Awasi `T-101` agar tidak turun mendekati `10%` dan tangki produk agar tidak melewati `80%–90%`.
* **Kecepatan Aliran Pipa & Titik LED:** Aliran putus-putus yang melambat menandakan hambatan; titik LED (hijau/kuning/merah) memberi sinyal cepat status mekanis unit.
* **Validasi Silang:** Bandingkan visual kanvas, mode overlay `THERM` / `PRESS`, dan unit tetangga untuk membongkar *Sensor Drift*.

### FAQ — Bab 5

**1. Bagaimana cara memastikan bahwa sebuah unit mengalami *Sensor Drift* dan bukan sekadar operasi yang sangat stabil?**
Bandingkan pembacaan unit tersebut dengan unit hulu/hilir dan indikator visual kanvas. Jika grafik suhu `ADU-101` datar tidak wajar sementara suhu `F-101` melonjak dan api `FL-01` membesar, segera jalankan **`CALIBRATE`**.

**2. Mengapa tampilan `EVENT LOG` tidak otomatis turun ke pesan terbaru?**
Periksa tombol **`AUTO`** di bagian atas panel `EVENT LOG` dan klik kembali untuk mengaktifkan guliran otomatis.

**3. Apa arti grafik `FLOW` yang bergerak naik-turun tajam seperti gigi gergaji?**
Pola osilasi tajam merupakan gejala khas **Kavitasi Pompa (*Pump Cavitation*)** akibat level `T-101` di bawah 10% atau suhu fluida terlalu panas di sisi hisap.

**4. Bagaimana cara tercepat menemukan lokasi unit yang disebut dalam peringatan merah di `EVENT LOG`?**
Klik langsung baris pesan peringatan tersebut di dalam konsol `EVENT LOG` untuk menyorot unitnya secara otomatis.

---

## Bab 6: Manajemen Kontrak & Ekonomi Kilang

Di balik setiap derajat panas yang dibakar di dalam tungku dan setiap barel produk yang mengalir ke tangki penyimpanan, ada neraca keuangan yang terus berdetak setiap detik. Bahan bakar gas untuk tungku `F-101`, daya listrik pompa, hingga pengiriman tim teknisi lapangan semuanya menggerogoti cadangan kas—sementara pemasukan besar cair ketika kontrak pengiriman klien dituntaskan tepat waktu dan sesuai standar mutu.

### 6.1 Memenuhi Target Volume, Kualitas (*Spec Purity*), dan Tenggat Kontrak

Setiap kontrak komersial menuntut pemenuhan empat parameter utama:
* **Produk & Tangki Sumber** (misalnya Diesel `CNT-104` dari `T-204`).
* **Target Volume (`Target BBL`)** yang harus terkumpul dan terkirim.
* **Standar Kemurnian (`Min Quality %`)** agar produk tidak dianggap *off-spec*.
* **Kepatuhan Keselamatan (`Min HSE Score`) & Tenggat Waktu.**

Langkah optimalisasi penyelesaian kontrak:
1. **Arahkan Yield ke Fraksi Kontrak:** Sesuaikan suhu `F-101` dan bukaan katup (`V-101` / `V-103`) secara bertahap sambil memantau `CUT QUALITY` dan `Spec Purity`.
2. **Cegah Kontaminasi Bahan Baku:** Saat terjadi *Heavy Sour Slug*, naikkan suhu `F-101` secara terukur agar pemisahan fraksi tidak mencemari tangki hilir.
3. **Antisipasi *Tanker Loading Delay*:** Turunkan laju umpan (*turndown rate*) atau geser suhu pemisahan agar tangki produk tidak meluap hingga 100%.

Setelah seluruh kontrak tuntas, indikator di *Header* berubah menjadi **`ALL CONTRACTS COMPLETE`** (*Free Operation Mode*).

### 6.2 Mengelola Arus Kas, Biaya Bahan Bakar, dan Biaya Perawatan

* **Biaya Bahan Bakar Tungku:** Melonjak drastis jika `E-101` mengalami *fouling*.
* **Biaya Perawatan (`REPAIR`):** Memotong kas sesuai tarif peralatan, namun jauh lebih hemat dibandingkan perbaikan darurat akibat kerusakan fatal.
* **Denda Kontrak & Kerugian Kebocoran:** Kegagalan tenggat menjatuhkan denda, sedangkan kebocoran pipa menghilangkan produk setiap detik.
* **Batas Kredit & Kebangkrutan:** Defisit kas yang melewati batas kredit menghentikan operasi secara paksa (*Insolvency*).

### FAQ — Bab 6

**1. Mengapa angka di bawah `CASH RESERVE` sering bertanda minus padahal kilang berjalan normal?**
Angka tersebut adalah arus kas bersih per jam (*net cash flow*). Biaya operasional dipotong kontinu setiap jam, sedangkan imbalan besar kontrak cair saat pengiriman selesai.

**2. Apa yang terjadi jika kualitas produk (`Spec Purity`) turun di bawah syarat kontrak?**
Produk *off-spec* tidak memenuhi syarat minimum kontrak dan dapat memicu penalti atau menghambat penyelesaian pengiriman.

**3. Mana yang lebih hemat: menunda `REPAIR` atau segera memperbaiki unit yang aus?**
Segera melakukan perawatan preventif jauh lebih hemat karena mencegah *fouling* parah, kebocoran berkepanjangan, dan kerusakan fatal.

**4. Apakah permainan langsung berakhir setelah semua kontrak selesai?**
Tidak. Aplikasi beralih ke **`Free Operation Mode`** agar Anda tetap bisa mengoperasikan kilang secara bebas.

---

## Bab 7: Panduan Penanganan Gangguan (*Random Events*)

Sirine ruang kendali jarang berbunyi untuk satu alasan kecil. Gesekan mekanis, kerak panas, korosi bahan baku, hingga badai eksternal sewaktu-waktu dapat mengubah kondisi `NOMINAL` menjadi situasi darurat dalam hitungan menit.

### 7.1 Fouling pada Heat Exchanger (`E-101`)
* **Pemicu:** Akumulasi waktu operasi lama atau pengolahan *heavy crude* terus-menerus.
* **Gejala:** Suhu keluaran `E-101` turun perlahan, efisiensi termal merosot, biaya bahan bakar `F-101` naik.
* **Dampak:** Biaya energi membengkak dan produksi berisiko *off-spec*.
* **Mitigasi:** Alihkan melalui *bypass* jika tersedia, turunkan *flow rate* sementara, lalu klik **`REPAIR`** pada `E-101`.

### 7.2 Aktuator Katup Macet (*Valve Stuck*)
* **Pemicu:** Kesehatan (*health*) katup < 40% atau lonjakan tekanan mendadak.
* **Gejala:** *Slider* bukaan katup terkunci, *flow rate* statis, muncul ikon peringatan mekanis.
* **Dampak:** Ketidakseimbangan massa (*backpressure* atau kehabisan fluida).
* **Mitigasi:** Kompensasi aliran lewat katup/unit terdekat dan klik **`REPAIR`** pada katup terkait.

### 7.3 Kegagalan Air Pendingin (*Cooling Water Drop*)
* **Pemicu:** Kerusakan pompa menara pendingin atau suhu ambien ekstrem.
* **Gejala:** Kepulan uap pendingin menipis, suhu `C-101` melonjak, tekanan puncak `ADU-101` meroket ke zona merah.
* **Dampak:** Pembuangan gas paksa ke `FL-01` (HSE anjlok) hingga risiko ledakan *overpressure*.
* **Mitigasi:** Aktifkan **`BACKUP PUMP`** pada `C-101`, lalu turunkan *flow rate* dan suhu `F-101`.

### 7.4 Pergantian Feedstock Mendadak (*Heavy Sour Slug*)
* **Pemicu:** Pasokan *crude oil* dengan °API rendah dan %wt Sulfur tinggi.
* **Gejala:** Pembacaan °API turun dan Sulfur naik di `T-101`; *yield* fraksi ringan anjlok sementara residu menumpuk.
* **Dampak:** Korosi pipa 2× lebih cepat, produk terkontaminasi sulfur, `T-205` cepat penuh.
* **Mitigasi:** Naikkan suhu `F-101` bertahap dan jadwalkan perawatan inspeksi korosi lebih rutin.

### 7.5 Coking pada Tabung Tungku (`F-101`)
* **Pemicu:** Suhu `F-101` mendekati batas maksimum disertai *flow rate* terlalu rendah.
* **Gejala:** *Hotspot* ekstrem di mode **`THERM`** dan pembesaran *pressure drop* melintasi tungku.
* **Dampak:** Tabung tungku pecah (*tube rupture*), kebakaran internal, dan ESD paksa.
* **Mitigasi:** Naikkan *flow rate* sementara sambil menurunkan target suhu `F-101`; jalankan *decoking* via **`REPAIR`**.

### 7.6 Kavitasi Pompa Utama (*Pump Cavitation*)
* **Pemicu:** Level `T-101` < 10% atau suhu fluida terlalu panas di sisi hisap.
* **Gejala:** Grafik `FLOW` berosilasi liar, *health* pompa turun cepat, ikon pompa berkedip kuning/merah.
* **Dampak:** Kerusakan permanen pada *impeller* yang menghentikan aliran.
* **Mitigasi:** Tekan **`STOP UNIT`** pada pompa utama, aktifkan **`BACKUP PUMP`**, turunkan permintaan laju alir, dan pastikan level tangki hulu pulih.

### 7.7 Kebocoran Seal Pipa Tekanan Tinggi
* **Pemicu:** Korosi *sour crude* atau paparan tekanan di zona kuning berkepanjangan.
* **Gejala:** Partikel asap/kabut hidrokarbon muncul di kanvas, tekanan hilir turun, `HSE SCORE` berkurang tiap detik.
* **Dampak:** Kerugian volume produk, denda lingkungan berat, hingga risiko kebakaran.
* **Mitigasi:** Isolasi segmen bocor, turunkan tekanan sistem, dan segera kirim tim lewat **`REPAIR`**.

### 7.8 Gangguan Listrik Eksternal (*Grid Power Dip*) & *Load Shedding*
* **Pemicu:** Badai atau kegagalan gardu induk eksternal.
* **Gejala:** Notifikasi merah di `EVENT LOG`, kapasitas daya turun ke batas generator cadangan (misal 60%), pompa sekunder mati.
* **Dampak:** *Blackout* total jika beban melampaui kapasitas generator, memicu *overpressure* serentak.
* **Mitigasi:** Lakukan ***load shedding*** dengan menekan **`STOP UNIT`** pada unit non-esensial dan pertahankan daya hanya untuk pendinginan dan sirkulasi utama.

### 7.9 Kegagalan Sensor (*Sensor Drift*) & Kalibrasi Instrumen
* **Pemicu:** Kesalahan kalibrasi instrumen atau interferensi elektronik pada unit yang jarang dirawat.
* **Gejala:** Angka sensor datar (*flatline*) atau bertolak belakang dengan unit tetangga dan visual kanvas.
* **Dampak:** Keputusan keliru berdasarkan data palsu yang berujung *off-spec* atau insiden fatal.
* **Mitigasi:** Lakukan *cross-check* dengan unit hulu/hilir dan visual kanvas, lalu klik **`CALIBRATE`**.

### 7.10 Kemacetan Pengiriman (*Tanker Loading Delay*)
* **Pemicu:** Cuaca buruk di pelabuhan menunda pengosongan tangki selama 12–24 jam simulasi.
* **Gejala:** Level tangki produk terus merangkak menuju 90%–100% tanpa pengurangan.
* **Dampak:** *Backpressure* keras ke `ADU-101`, memaksa buangan ke *flare* atau *trip* darurat.
* **Mitigasi:** Turunkan laju produksi total (*turndown rate*) dan geser suhu kolom ke fraksi yang tangkinya masih lega.

### 7.11 Mencegah Efek Domino (*Event Chaining*) dengan Perawatan Preventif

Satu gangguan yang dibiarkan dapat memicu efek domino ke insiden lain (misalnya *Grid Power Dip* → *Cooling Water Drop* → lonjakan *flare*). Jalankan perawatan preventif dengan menekan **`REPAIR`** sebelum `EQUIPMENT INTEGRITY` jatuh ke zona merah (terutama katup sebelum < 40%) untuk menekan probabilitas gangguan berbasis keausan.

### FAQ — Bab 7

**1. Jika terjadi dua gangguan sekaligus (misalnya *Cooling Water Drop* dan *Fouling* `E-101`), mana yang ditangani lebih dulu?**
Selalu prioritaskan gangguan yang mengancam tekanan `ADU-101` dan keselamatan—tangani *Cooling Water Drop* terlebih dahulu, baru bersihkan *fouling* `E-101`.

**2. Saat *Grid Power Dip*, unit mana yang paling aman dimatikan sementara?**
Matikan pompa transfer produk sekunder yang tangki hilirnya masih longgar; jangan pernah mematikan pendingin `C-101` saat `F-101` masih beroperasi.

**3. Mengapa tombol `REPAIR` butuh waktu dan tidak langsung instan?**
Setiap perbaikan mensimulasikan durasi kerja teknisi lapangan (`MAINTENANCE IN PROGRESS`). Siapkan kompensasi aliran atau aktifkan `BACKUP PUMP` sebelum mengirim tim perbaikan.

**4. Apakah `CALIBRATE` dapat memperbaiki kerusakan fisik seperti kebocoran pipa?**
Tidak. `CALIBRATE` hanya memperbaiki penyimpangan sensor (*Sensor Drift*); kerusakan fisik tetap memerlukan **`REPAIR`**.

---

## Bab 8: Prosedur Darurat & Kondisi Akhir Shift

Ada momen di ruang kendali ketika seluruh langkah korektif terasa kalah cepat dibandingkan jarum tekanan yang terus merayap ke batas merah. Di saat-saat genting seperti itulah tombol merah di sudut kanan atas layar berdiri sebagai benteng pertahanan terakhir.

### 8.1 Kapan dan Cara Mengaktifkan **HOLD ESD** (*Emergency Shutdown*)

Aktifkan **HOLD ESD** apabila tekanan puncak `ADU-101` terus melonjak meski pendingin cadangan menyala dan suhu `F-101` diturunkan, terjadi efek domino tak terkendali, atau kebocoran parah mengancam keselamatan fasilitas.

Langkah aktivasi (*hold-to-confirm*):
1. Arahkan kursor ke tombol merah **`HOLD ESD`** di sudut kanan atas *Header*.
2. Tekan dan **tahan tombol kiri mouse** selama **1,5 detik** hingga bilah progres terisi penuh.
3. Status berubah menjadi **`ESD`**, seluruh *slider* serta tombol daya/cadangan terkunci aman, dan unit utama diisolasi untuk menurunkan suhu serta tekanan.
4. Setelah seluruh parameter stabil dan kerusakan selesai diperbaiki, lakukan reset ESD untuk menghidupkan kembali operasi secara bertahap.

### 8.2 Kondisi Menang (*Campaign Complete*) & Kondisi Kalah

* **Menang — *Campaign Complete*:** Seluruh kontrak pengiriman selesai tepat waktu sesuai volume, kualitas, dan standar HSE.
* **Kalah — Ledakan Katastropik (*ADU-101 Vessel Rupture*):** Tekanan/panas menara `ADU-101` menembus batas desain baja.
* **Kalah — Pencabutan Izin (*HSE License Revoked*):** Indeks `HSE SCORE` merosot di bawah ambang regulasi.
* **Kalah — Kebangkrutan (*Insolvency*):** Defisit kas melampaui batas kredit kilang.

### 8.3 Penilaian KPI Akhir & Peringkat Operator

Setiap akhir sesi dicatat otomatis ke tabel `high_scores` di basis data SQLite dengan lima metrik utama: **Days Survived**, **Final Cash USD**, **Avg HSE Score**, **Efficiency Score**, dan **Operator Rank (`Rank Tier`)**. Daftar peringkat diurutkan berdasarkan `Efficiency Score` tertinggi dan `Final Cash USD` terbesar.

### FAQ — Bab 8

**1. Apakah mengaktifkan `HOLD ESD` langsung membuat permainan berakhir (*Game Over*)?**
Tidak. `HOLD ESD` adalah prosedur pengaman untuk menstabilkan kilang agar tidak meledak; Anda tetap dapat memperbaiki unit dan melanjutkan operasi setelah aman.

**2. Mengapa *slider* tidak bisa digeser saat status `ESD` aktif?**
Sistem sengaja mengunci kendali *setpoint*, daya, dan pompa cadangan selama isolasi darurat; Anda tetap bisa menjalankan `REPAIR` untuk membereskan sumber masalah.

**3. Apakah riwayat skor tetap tersimpan setelah aplikasi ditutup?**
Ya, tersimpan permanen di tabel `high_scores` pada basis data SQLite lokal.

**4. Bagaimana cara memperoleh peringkat operator tertinggi?**
Selesaikan semua kontrak tanpa penalti kualitas, jaga rata-rata `HSE SCORE` mendekati 100%, minimalkan kebocoran dan *flare*, serta pertahankan efisiensi peralatan lewat perawatan preventif.

---

## Bab 9: Manajemen Sesi, Audio, & Pengaturan Sistem

Sebuah *shift* pengoperasian kilang yang panjang tidak selalu harus diselesaikan dalam sekali duduk. Di balik antarmuka SCADA **FRACTIONATE**, sistem penyimpanan transaksional SQLite, mesin audio *multi-channel*, serta berkas konfigurasi portabel bekerja senyap menjaga kemajuan *shift* dan preferensi Anda tetap aman.

### 9.1 QuickSave, QuickLoad, dan Sistem AutoSave

Seluruh kemajuan disimpan secara atomik ke basis data SQLite (mencakup waktu simulasi, kas, skor HSE, status seluruh unit, kontrak aktif, dan 64 entri *Event Log* terakhir):

* **`SAVE` (*QuickSave*):** Menyimpan kondisi kilang saat ini ke slot `QUICKSAVE`.
* **`LOAD` (*QuickLoad*):** Memuat kembali kondisi kilang dari slot `QUICKSAVE` terakhir.
* **Sistem `AutoSave`:** Menyimpan otomatis secara berkala ke slot `AUTOSAVE` (bawaan setiap 10 menit, dapat diatur `0–120` menit di `settings.ini`) serta saat aplikasi ditutup selagi *shift* aktif. Sesi `AUTOSAVE` terbaru otomatis dilanjutkan saat aplikasi dibuka kembali.

### 9.2 Pengaturan Audio (`SFX` / Mute) dan Opsi Tampilan (`CFG`, Anti-Aliasing, Perf HUD)

* **Kontrol Audio (`SFX` / Tombol `M`):** Mesin audio **`BASS.dll`** memutar suara *ambient* mesin, efek klik, penyetelan katup, kavitasi, dan sirene secara bersamaan tanpa saling memutus. Klik **`SFX`** atau tekan **`M`** untuk membisukan/mengaktifkan seluruh audio. Volume tiap kanal (`MasterVolume`, `AmbientVolume`, `SFXVolume`, `AlarmVolume`) dapat disesuaikan di bagian `[Audio]` pada `settings.ini`.
* **Opsi Tampilan (`CFG` & `F3`):** Klik **`CFG`** untuk meninjau konfigurasi *runtime* serta menghidupkan/mematikan **Anti-Aliasing** (langsung disimpan ke `settings.ini`) atau **Perf HUD** (juga bisa lewat tombol **`F3`**).
* **Kustomisasi `settings.ini`:** Ukuran jendela terakhir disimpan otomatis saat keluar. Pengaturan lanjutan seperti `TargetRenderFPS`, `TelemetryRefreshFPS`, `DefaultOverlayMode`, `ESDConfirmHoldMs`, hingga *Random Events* dan *Event Chaining* dapat disesuaikan langsung pada `settings.ini`.

### FAQ — Bab 9

**1. Bagaimana cara memulai *shift* benar-benar baru jika aplikasi selalu memuat `AUTOSAVE`?**
Tutup aplikasi, hapus atau pindahkan berkas basis data SQLite sesuai jalur `DatabaseFile` di `settings.ini`, lalu jalankan ulang aplikasi.

**2. Apakah saya perlu membuat `settings.ini` secara manual jika terhapus?**
Tidak perlu. Aplikasi otomatis memuat nilai bawaan aman dan membuatkan berkas `settings.ini` baru.

**3. Mengapa nilai volume di `settings.ini` tetap memakai titik (`0.80`) pada Windows berbahasa Indonesia?**
Sistem konfigurasi menggunakan format desimal invarian (titik `.`) agar berkas pengaturan tetap portabel di semua pengaturan regional Windows.

**4. Apakah mematikan suara lewat tombol `SFX` menonaktifkan alarm visual?**
Tidak. Tombol `SFX` hanya membisukan audio; seluruh indikator visual alarm pada *Header*, lampu LED unit, *Unit Inspector*, dan `EVENT LOG` tetap aktif sepenuhnya.