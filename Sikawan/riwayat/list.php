<?php
/**
 * riwayat/list.php  (Riwayat Transaksi)
 * Tabel transaksi dalam periode terpilih (terbaru di atas) + ringkasan.
 * Admin bisa memfilter/mencetak laporan dan mengosongkan riwayat; Kasir melihat semua transaksi.
 */
require_once __DIR__ . '/../includes/koneksi.php';
require_once __DIR__ . '/../includes/helpers.php';
require_login();

$admin = adalah_admin();
$pilihanPeriode = ['semua', 'hari', 'minggu', 'bulan'];
$periode = $admin && in_array($_GET['periode'] ?? '', $pilihanPeriode, true)
    ? $_GET['periode']
    : 'semua';
$bulanInput = $_GET['bulan'] ?? date('n');
$bulanAcuan = is_string($bulanInput) || is_int($bulanInput)
    ? filter_var($bulanInput, FILTER_VALIDATE_INT)
    : false;
if ($bulanAcuan === false || $bulanAcuan < 1 || $bulanAcuan > 12) {
    $bulanAcuan = (int)date('n');
}
$namaBulan = [
    1 => 'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
    'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember',
];
$tahunAcuan = (int)date('Y');
$parameterRentang = [];
$kondisiPeriode = '';

if ($periode === 'hari') {
    $mulai = new DateTimeImmutable('today');
    $sampai = $mulai->modify('+1 day');
    $periodeLabel = 'Hari ini';
} elseif ($periode === 'minggu') {
    $hariIni = new DateTimeImmutable('today');
    $mulai = $hariIni->modify('monday this week');
    $sampai = $mulai->modify('+7 days');
    $periodeLabel = 'Minggu ini';
} elseif ($periode === 'bulan') {
    $mulai = new DateTimeImmutable(sprintf('%04d-%02d-01', $tahunAcuan, $bulanAcuan));
    $sampai = $mulai->modify('+1 month');
    $periodeLabel = $namaBulan[$bulanAcuan] . ' ' . $tahunAcuan;
} else {
    $periodeLabel = 'Semua transaksi';
}

if ($periode !== 'semua') {
    $kondisiPeriode = ' AND tanggal >= ? AND tanggal < ?';
    $parameterRentang = [$mulai->format('Y-m-d H:i:s'), $sampai->format('Y-m-d H:i:s')];
    $rentangLabel = $mulai->format('d-m-Y') . ' s.d. ' . $sampai->modify('-1 day')->format('d-m-Y');
} else {
    $rentangLabel = 'Seluruh transaksi aktif';
}

$st = $pdo->prepare(
    'SELECT id, kode, tanggal, kasir_nama, tipe, metode, subtotal, pajak, total
     FROM view_pesanan_aktif
     WHERE TRUE' . $kondisiPeriode . '
     ORDER BY id DESC'
);
$st->execute($parameterRentang);
$daftar = $st->fetchAll();
$st = $pdo->prepare(
    "SELECT COUNT(*) AS jml, COALESCE(SUM(subtotal),0) AS subtotal,
            COALESCE(SUM(total),0) AS total, COALESCE(SUM(pajak),0) AS pajak,
            COUNT(*) FILTER (WHERE metode = 'Tunai') AS tunai,
            COUNT(*) FILTER (WHERE metode = 'QRIS') AS qris
     FROM pesanan
     WHERE dihapus_pada IS NULL" . $kondisiPeriode
);
$st->execute($parameterRentang);
$rekap = $st->fetch();

$judul_halaman = 'Riwayat Transaksi';
$menu_aktif    = 'riwayat';
$kelas_body    = 'riwayat-page';
require __DIR__ . '/../includes/header.php';
?>

<section class="page-head" aria-labelledby="judul-riwayat">
    <div>
        <h2 id="judul-riwayat" class="t">Riwayat Transaksi</h2>
        <p class="mut">Rekapitulasi penjualan · <?= e($periodeLabel) ?> (<?= e($rentangLabel) ?>)</p>
    </div>
    <div class="riwayat-tools noprint">
        <div class="riwayat-actions">
            <?php if ($admin): ?>
                <form class="inline" action="proses_kosongkan.php" method="post"
                      data-konfirmasi="Kosongkan seluruh riwayat transaksi?">
                    <?= csrf_field() ?>
                    <button type="submit" class="btn o">Kosongkan Riwayat</button>
                </form>
                <button type="button" class="btn g" data-cetak>Cetak Laporan</button>
            <?php endif; ?>
        </div>
        <?php if ($admin): ?>
            <form class="period-filter" action="list.php" method="get" data-auto-filter>
                <label for="periode-riwayat" class="sr-only">Filter riwayat</label>
                <select id="periode-riwayat" name="periode">
                    <option value="semua" <?= $periode === 'semua' ? 'selected' : '' ?>>Semua transaksi</option>
                    <option value="hari" <?= $periode === 'hari' ? 'selected' : '' ?>>Hari ini</option>
                    <option value="minggu" <?= $periode === 'minggu' ? 'selected' : '' ?>>Minggu ini</option>
                    <option value="bulan" <?= $periode === 'bulan' ? 'selected' : '' ?>>Bulan</option>
                </select>
                <?php if ($periode === 'bulan'): ?>
                    <label for="bulan-riwayat" class="sr-only">Pilih bulan laporan</label>
                    <select id="bulan-riwayat" name="bulan">
                        <?php foreach ($namaBulan as $nomorBulan => $labelBulan): ?>
                            <option value="<?= $nomorBulan ?>" <?= $bulanAcuan === $nomorBulan ? 'selected' : '' ?>>
                                <?= e($labelBulan) ?>
                            </option>
                        <?php endforeach; ?>
                    </select>
                <?php endif; ?>
            </form>
        <?php else: ?>
            <span class="history-all-label">Semua transaksi</span>
        <?php endif; ?>
    </div>
</section>

<section class="report-print-header" aria-label="Informasi laporan">
    <p class="report-print-brand">WARUNG SAMBEL OREK TUGU 17</p>
    <h1>Laporan Transaksi Penjualan</h1>
    <p>Periode: <?= e($periodeLabel) ?> (<?= e($rentangLabel) ?>)</p>
    <p>Dicetak pada: <?= e(date('d-m-Y H:i')) ?> WIB</p>
</section>

<section class="report-summary" aria-label="Ringkasan laporan">
    <div><span>Jumlah transaksi</span><b><?= (int)$rekap['jml'] ?></b></div>
    <div><span>Subtotal penjualan</span><b><?= rupiah($rekap['subtotal']) ?></b></div>
    <div><span>Total pajak</span><b><?= rupiah($rekap['pajak']) ?></b></div>
    <div><span>Total omzet</span><b><?= rupiah($rekap['total']) ?></b></div>
    <div><span>Tunai / QRIS</span><b><?= (int)$rekap['tunai'] ?> / <?= (int)$rekap['qris'] ?></b></div>
</section>

<section class="card scroll-x scroll-after-eight mt-20" aria-label="Tabel transaksi"
         data-scroll-after-eight>
    <table class="rs">
        <caption class="sr-only">Daftar transaksi</caption>
        <thead>
            <tr>
                <th scope="col">Order ID</th><th scope="col">Waktu</th><th scope="col">Tipe / Metode</th>
                <th scope="col">Subtotal &amp; Pajak</th><th scope="col" class="teks-kanan">Total Akhir</th>
            </tr>
        </thead>
        <tbody>
        <?php foreach ($daftar as $p): ?>
            <tr>
                <td>
                    <b>#<?= e($p['kode']) ?></b><br>
                    <span class="pill">Selesai</span>
                    <a class="btn g noprint" style="padding:1px 8px;font-size:11px"
                       href="struk.php?<?= e(http_build_query([
                           'id' => (int)$p['id'],
                           'periode' => $periode,
                           'bulan' => $bulanAcuan,
                       ])) ?>">Struk</a>
                </td>
                <td>
                    <time datetime="<?= e($p['tanggal']) ?>"><?= date('j M Y', strtotime($p['tanggal'])) ?></time>
                    <div class="sm mut"><?= date('H:i', strtotime($p['tanggal'])) ?> | Kasir: <?= e($p['kasir_nama']) ?></div>
                </td>
                <td>
                    <span class="pill d"><?= e($p['tipe']) ?></span>
                    <div class="sm mut">Via: <?= e($p['metode']) ?></div>
                </td>
                <td>Sub: <?= rupiah($p['subtotal']) ?><div class="sm red">Tax: <?= rupiah($p['pajak']) ?></div></td>
                <td class="teks-kanan"><b class="grn" style="font-size:16px"><?= rupiah($p['total']) ?></b></td>
            </tr>
        <?php endforeach; ?>
        <?php if (!$daftar): ?>
            <tr><td colspan="5" class="mut">Belum ada transaksi untuk <?= e($periodeLabel) ?> (<?= e($rentangLabel) ?>).</td></tr>
        <?php endif; ?>
        </tbody>
    </table>
</section>

<?php require __DIR__ . '/../includes/footer.php'; ?>
