-- Skema basis data Sikawan untuk PostgreSQL.
-- Aman dijalankan berulang kali: skrip ini tidak menghapus tabel atau data.
-- CREATE TABLE IF NOT EXISTS tidak otomatis memperbarui semua skema lama.

BEGIN;

CREATE TABLE IF NOT EXISTS users (
    id        INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username  VARCHAR(30)  NOT NULL UNIQUE,
    password  VARCHAR(255) NOT NULL,
    nama      VARCHAR(50)  NOT NULL,
    role      VARCHAR(10)  NOT NULL DEFAULT 'Kasir'
              CHECK (role IN ('Admin', 'Kasir'))
);

CREATE TABLE IF NOT EXISTS menu (
    id           INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nama         VARCHAR(40) NOT NULL CHECK (BTRIM(nama) <> ''),
    kategori     VARCHAR(10) NOT NULL
                 CHECK (kategori IN ('Makanan', 'Minuman', 'Snack', 'Paket')),
    harga        INTEGER NOT NULL CHECK (harga >= 500 AND harga <= 1000000 AND harga % 500 = 0),
    foto         VARCHAR(100),
    terjual      INTEGER NOT NULL DEFAULT 0 CHECK (terjual >= 0),
    tersedia     BOOLEAN NOT NULL DEFAULT TRUE,
    dihapus_pada TIMESTAMP,
    dihapus_oleh INTEGER REFERENCES users(id) ON DELETE SET NULL
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_menu_nama_aktif
    ON menu (LOWER(nama))
    WHERE dihapus_pada IS NULL;

CREATE TABLE IF NOT EXISTS pesanan (
    id            INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    kode          VARCHAR(20) NOT NULL UNIQUE,
    tanggal       TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    tipe          VARCHAR(10) NOT NULL CHECK (tipe IN ('Dine-in', 'Bungkus')),
    meja          VARCHAR(10),
    metode        VARCHAR(10) NOT NULL CHECK (metode IN ('Tunai', 'QRIS')),
    subtotal      INTEGER NOT NULL CHECK (subtotal >= 0),
    pajak         INTEGER NOT NULL CHECK (pajak >= 0),
    total         INTEGER NOT NULL CHECK (total = subtotal + pajak),
    uang_diterima INTEGER NOT NULL CHECK (uang_diterima >= total),
    catatan       VARCHAR(255),
    kasir_id      INTEGER REFERENCES users(id) ON DELETE SET NULL,
    kasir_nama    VARCHAR(50) NOT NULL,
    dihapus_pada  TIMESTAMP,
    dihapus_oleh  INTEGER REFERENCES users(id) ON DELETE SET NULL
);

-- Menyesuaikan instalasi lama yang sebelumnya memakai VARCHAR(12).
ALTER TABLE pesanan
    ALTER COLUMN kode TYPE VARCHAR(20);

-- Nomor meja tidak lagi wajib pada pesanan dine-in; kolom dipertahankan
-- untuk data transaksi lama.
DO $$
DECLARE
    batas_meja RECORD;
BEGIN
    FOR batas_meja IN
        SELECT conname
        FROM pg_constraint
        WHERE conrelid = 'pesanan'::regclass
          AND contype = 'c'
          AND pg_get_constraintdef(oid) ILIKE '%meja%'
    LOOP
        EXECUTE format('ALTER TABLE pesanan DROP CONSTRAINT %I', batas_meja.conname);
    END LOOP;
END $$;

CREATE INDEX IF NOT EXISTS ix_pesanan_aktif_tanggal
    ON pesanan (tanggal DESC)
    WHERE dihapus_pada IS NULL;

CREATE TABLE IF NOT EXISTS pesanan_item (
    id         INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pesanan_id INTEGER NOT NULL REFERENCES pesanan(id) ON DELETE CASCADE,
    menu_id    INTEGER REFERENCES menu(id) ON DELETE SET NULL,
    nama       VARCHAR(40) NOT NULL,
    harga      INTEGER NOT NULL CHECK (harga >= 0),
    qty        INTEGER NOT NULL CHECK (qty > 0),
    catatan    VARCHAR(255)
);

ALTER TABLE pesanan_item
    ADD COLUMN IF NOT EXISTS catatan VARCHAR(255);

CREATE INDEX IF NOT EXISTS ix_pesanan_item_pesanan_id
    ON pesanan_item (pesanan_id);

-- View transaksi aktif: nama kasir selalu dibaca dari users.
-- Nama yang tersimpan di pesanan dipakai sebagai arsip jika akun kasir sudah dihapus.
CREATE OR REPLACE VIEW view_pesanan_aktif AS
SELECT
    p.id,
    p.kode,
    p.tanggal,
    COALESCE(u.nama, p.kasir_nama) AS kasir_nama,
    p.tipe,
    p.meja,
    p.metode,
    p.subtotal,
    p.pajak,
    p.total,
    p.uang_diterima,
    p.catatan
FROM pesanan AS p
LEFT JOIN users AS u ON u.id = p.kasir_id
WHERE p.dihapus_pada IS NULL;

-- View menu terlaris: total penjualan dihitung dari qty pada pesanan aktif,
-- bukan dari penghitung tersimpan di tabel menu.
CREATE OR REPLACE VIEW view_menu_terlaris AS
SELECT
    m.id,
    m.nama,
    m.kategori,
    m.harga,
    m.foto,
    m.tersedia,
    COALESCE(penjualan.terjual, 0) AS terjual
FROM menu AS m
LEFT JOIN (
    SELECT pi.menu_id, SUM(pi.qty) AS terjual
    FROM pesanan_item AS pi
    JOIN pesanan AS p ON p.id = pi.pesanan_id
    WHERE p.dihapus_pada IS NULL
    GROUP BY pi.menu_id
) AS penjualan ON penjualan.menu_id = m.id
WHERE m.dihapus_pada IS NULL;

-- View rincian item untuk laporan, termasuk nama kasir dari tabel users.
CREATE OR REPLACE VIEW view_detail_pesanan AS
SELECT
    p.id AS pesanan_id,
    p.kode,
    p.tanggal,
    p.kasir_nama,
    p.tipe,
    p.metode,
    pi.id AS item_id,
    pi.menu_id,
    pi.nama AS menu_nama,
    pi.harga,
    pi.qty,
    pi.harga * pi.qty AS total_item
FROM view_pesanan_aktif AS p
JOIN pesanan_item AS pi ON pi.pesanan_id = p.id;

-- View rekap penjualan per hari dari transaksi aktif.
CREATE OR REPLACE VIEW view_ringkasan_penjualan_harian AS
SELECT
    p.tanggal::date AS tanggal,
    COUNT(*) AS jumlah_transaksi,
    SUM(p.subtotal) AS total_subtotal,
    SUM(p.pajak) AS total_pajak,
    SUM(p.total) AS total_omzet
FROM view_pesanan_aktif AS p
GROUP BY p.tanggal::date;

COMMIT;

-- ============================================================
-- CONTOH LAPORAN RIWAYAT PESANAN BULAN BERJALAN
-- ============================================================

-- Contoh menampilkan daftar menu yang belum dihapus.
SELECT
    id        AS "ID Menu",
    nama      AS "Nama Menu",
    kategori  AS "Kategori",
    harga     AS "Harga",
    tersedia  AS "Tersedia",
    terjual   AS "Jumlah Terjual"
FROM view_menu_terlaris
ORDER BY id;

-- 1. Daftar pesanan aktif bulan ini (satu baris per pesanan).
WITH periode AS (
    SELECT
        date_trunc('month', CURRENT_DATE::timestamp) AS mulai,
        date_trunc('month', CURRENT_DATE::timestamp) + INTERVAL '1 month' AS sampai
),
pesanan_bulan_ini AS (
    SELECT p.*
    FROM view_pesanan_aktif AS p
    CROSS JOIN periode AS pr
    WHERE p.tanggal >= pr.mulai
      AND p.tanggal < pr.sampai
)
SELECT
    p.kode          AS "Kode Pesanan",
    p.tanggal       AS "Tanggal dan Waktu",
    p.kasir_nama    AS "Nama Kasir",
    p.tipe          AS "Tipe Pesanan",
    p.meja          AS "Nomor Meja",
    p.metode        AS "Metode Pembayaran",
    p.subtotal      AS "Subtotal",
    p.pajak         AS "Pajak",
    p.total         AS "Total",
    p.uang_diterima AS "Uang Diterima",
    p.catatan       AS "Catatan"
FROM pesanan_bulan_ini AS p
ORDER BY p.tanggal, p.id;

-- 2. Ringkasan jumlah dan nilai pesanan aktif bulan ini.
WITH periode AS (
    SELECT
        date_trunc('month', CURRENT_DATE::timestamp) AS mulai,
        date_trunc('month', CURRENT_DATE::timestamp) + INTERVAL '1 month' AS sampai
),
pesanan_bulan_ini AS (
    SELECT p.*
    FROM view_pesanan_aktif AS p
    CROSS JOIN periode AS pr
    WHERE p.tanggal >= pr.mulai
      AND p.tanggal < pr.sampai
)
SELECT
    COUNT(*)                   AS "Jumlah Transaksi",
    COALESCE(SUM(subtotal), 0) AS "Total Subtotal",
    COALESCE(SUM(pajak), 0)    AS "Total Pajak",
    COALESCE(SUM(total), 0)    AS "Total Omzet"
FROM pesanan_bulan_ini;

-- 3. Rincian item pesanan bulan ini (satu baris per item).
-- Total pesanan dapat berulang untuk beberapa item dalam pesanan yang sama.
WITH periode AS (
    SELECT
        date_trunc('month', CURRENT_DATE::timestamp) AS mulai,
        date_trunc('month', CURRENT_DATE::timestamp) + INTERVAL '1 month' AS sampai
),
pesanan_bulan_ini AS (
    SELECT p.id, p.kode, p.tanggal, p.kasir_nama
    FROM view_pesanan_aktif AS p
    CROSS JOIN periode AS pr
    WHERE p.tanggal >= pr.mulai
      AND p.tanggal < pr.sampai
)
SELECT
    p.kode            AS "Kode Pesanan",
    p.tanggal         AS "Tanggal dan Waktu",
    p.kasir_nama      AS "Nama Kasir",
    pi.menu_nama      AS "Nama Menu",
    pi.harga          AS "Harga Satuan",
    pi.qty            AS "Jumlah",
    pi.total_item     AS "Total Item"
FROM pesanan_bulan_ini AS p
JOIN view_detail_pesanan AS pi ON pi.pesanan_id = p.id
ORDER BY p.tanggal, p.id, pi.item_id;
