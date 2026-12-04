<?php
/**
 * kasir/proses_keranjang.php
 * Menerima semua tombol dari form keranjang. Nilai "aksi" berbentuk:
 *   tambah:ID  -> jumlah menu +1
 *   kurang:ID  -> jumlah menu -1 (hilang jika 0)
 *   hapus:ID   -> buang menu dari keranjang
 *   simpan     -> menyimpan opsi dan catatan menu
 *   bayar      -> menyimpan opsi lalu ke halaman pembayaran
 */
require_once __DIR__ . '/../includes/koneksi.php';
require_once __DIR__ . '/../includes/helpers.php';
require_login();
wajib_post('kasir/index.php');

/* ---------- 1. Simpan opsi pesanan dan catatan per menu ---------- */
$opsi = opsi_pesanan();
$tipe = $_POST['tipe'] ?? $opsi['tipe'];
$opsi['tipe'] = in_array($tipe, ['Makan di tempat', 'Bungkus'], true) ? $tipe : 'Makan di tempat';

$metode = $_POST['metode'] ?? $opsi['metode'];
$opsi['metode'] = in_array($metode, ['Tunai', 'QRIS'], true) ? $metode : 'Tunai';

unset($opsi['catatan'], $opsi['meja']);
$_SESSION['opsi'] = $opsi;

$catatanMenuPost = $_POST['catatan_menu'] ?? [];
if (!is_array($catatanMenuPost)) {
    $catatanMenuPost = [];
}
$_SESSION['catatan_menu'] = is_array($_SESSION['catatan_menu'] ?? null) ? $_SESSION['catatan_menu'] : [];
foreach ($_SESSION['keranjang'] ?? [] as $menuId => $qty) {
    $menuId = (int)$menuId;
    if (array_key_exists($menuId, $catatanMenuPost) && is_string($catatanMenuPost[$menuId])) {
        $_SESSION['catatan_menu'][$menuId] = mb_substr(trim($catatanMenuPost[$menuId]), 0, 255);
    }
}

/* ---------- 2. Jalankan aksi ---------- */
[$aksi, $id] = array_pad(explode(':', $_POST['aksi'] ?? '', 2), 2, '0');
$id = (int)$id;
$kembali = url_kembali('kasir/index.php');

switch ($aksi) {
    case 'tambah':
        // Hanya menu yang ada dan tersedia yang boleh masuk keranjang
        $st = $pdo->prepare('SELECT id FROM menu WHERE id = ? AND tersedia AND dihapus_pada IS NULL');
        $st->execute([$id]);
        if ($st->fetch()) {
            $_SESSION['keranjang'][$id] = ($_SESSION['keranjang'][$id] ?? 0) + 1;
        } else {
            flash_set('error', 'Menu tidak tersedia.');
        }
        break;

    case 'kurang':
        if (isset($_SESSION['keranjang'][$id])) {
            $_SESSION['keranjang'][$id]--;
            if ($_SESSION['keranjang'][$id] <= 0) {
                unset($_SESSION['keranjang'][$id]);
                unset($_SESSION['catatan_menu'][$id]);
            }
        }
        break;

    case 'hapus':
        unset($_SESSION['keranjang'][$id]);
        unset($_SESSION['catatan_menu'][$id]);
        break;

    case 'simpan':
        flash_set('ok', 'Pesanan disimpan sementara');
        break;

    case 'bayar':
        if (empty($_SESSION['keranjang'])) {
            flash_set('error', 'Pilih menu dulu.');
            break;
        }
        redirect('kasir/pembayaran.php');
}

redirect($kembali);
