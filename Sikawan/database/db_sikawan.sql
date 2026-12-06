-- Skema basis data Sikawan untuk PostgreSQL / Neon.
-- Skrip dapat dijalankan pada database baru maupun database lama.
-- Data transaksi tetap disimpan. Kolom meja lama akan dihapus.

BEGIN;
SET LOCAL search_path TO public;

-- 1. Tabel pengguna
CREATE TABLE IF NOT EXISTS users (
    id        INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username  VARCHAR(30)  NOT NULL UNIQUE,
    password  VARCHAR(255) NOT NULL,
    nama      VARCHAR(50)  NOT NULL,
    role      VARCHAR(10)  NOT NULL DEFAULT 'Kasir'
              CHECK (role IN ('Admin', 'Kasir'))
);

-- 2. Tabel menu
CREATE TABLE IF NOT EXISTS menu (
    id           INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nama         VARCHAR(40) NOT NULL CHECK (BTRIM(nama) <> ''),
    kategori     VARCHAR(10) NOT NULL
                 CHECK (kategori IN ('Lauk', 'Minuman', 'Snack', 'Paket')),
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

-- Ubah kategori lama "Makanan" menjadi "Lauk" dan perbarui batasan kategori.
ALTER TABLE menu DROP CONSTRAINT IF EXISTS menu_kategori_check;

UPDATE menu
SET kategori = 'Lauk'
WHERE kategori = 'Makanan';

ALTER TABLE menu
    ADD CONSTRAINT menu_kategori_check
    CHECK (kategori IN ('Lauk', 'Minuman', 'Snack', 'Paket'));

-- 3. Tabel pesanan
CREATE TABLE IF NOT EXISTS pesanan (
    id            INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    kode          VARCHAR(20) NOT NULL UNIQUE,
    tanggal       TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    tipe          VARCHAR(10) NOT NULL CHECK (tipe IN ('Dine-in', 'Bungkus')),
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

-- 4. Penyesuaian database lama
-- View lama dihapus sementara agar perubahan struktur tabel tidak terhalang.
DROP VIEW IF EXISTS view_detail_pesanan;
DROP VIEW IF EXISTS view_ringkasan_penjualan_harian;
DROP VIEW IF EXISTS view_menu_terlaris;
DROP VIEW IF EXISTS view_pesanan_aktif;

-- Pastikan kolom kode cukup panjang dan catatan tersedia di tabel pesanan.
ALTER TABLE pesanan
    ALTER COLUMN kode TYPE VARCHAR(20);

ALTER TABLE pesanan
    ADD COLUMN IF NOT EXISTS catatan VARCHAR(255);

-- CASCADE menghapus batasan atau objek lama yang masih bergantung pada kolom meja.
ALTER TABLE pesanan DROP COLUMN IF EXISTS meja CASCADE;

CREATE INDEX IF NOT EXISTS ix_pesanan_aktif_tanggal
    ON pesanan (tanggal DESC)
    WHERE dihapus_pada IS NULL;

-- 5. Tabel rincian item pesanan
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

-- 6. View untuk laporan
-- Nama kasir dibaca dari users. Nama arsip di pesanan dipakai jika akun dihapus.
CREATE OR REPLACE VIEW view_pesanan_aktif AS
SELECT
    p.id,
    p.kode,
    p.tanggal,
    COALESCE(u.nama, p.kasir_nama) AS kasir_nama,
    p.tipe,
    p.metode,
    p.subtotal,
    p.pajak,
    p.total,
    p.uang_diterima,
    p.catatan
FROM pesanan AS p
LEFT JOIN users AS u ON u.id = p.kasir_id
WHERE p.dihapus_pada IS NULL;

-- Jumlah terjual dihitung dari item pada pesanan yang masih aktif.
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

-- Rincian item untuk laporan.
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

-- Ringkasan penjualan harian.
CREATE OR REPLACE VIEW view_ringkasan_penjualan_harian AS
SELECT
    p.tanggal::date AS tanggal,
    COUNT(*) AS jumlah_transaksi,
    SUM(p.subtotal) AS total_subtotal,
    SUM(p.pajak) AS total_pajak,
    SUM(p.total) AS total_omzet
FROM view_pesanan_aktif AS p
GROUP BY p.tanggal::date;

-- 7. Selesai
COMMIT;
