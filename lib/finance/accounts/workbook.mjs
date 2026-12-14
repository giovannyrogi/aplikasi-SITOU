import ExcelJS from "exceljs";
import { MAX_ACCOUNT_IMPORT_ROWS } from "./schema.mjs";

class WorkbookFormatError extends Error {
  name = "WorkbookFormatError";
}

const categoryClasses = {
  "kas & bank": "asset",
  "aktiva lancar lainnya": "asset",
  "aktiva tetap": "asset",
  "akun piutang": "asset",
  "aktiva lainnya": "asset",
  persediaan: "asset",
  "kewajiban lancar lainnya": "liability",
  "akun hutang": "liability",
  "kewajiban jangka panjang": "liability",
  ekuitas: "equity",
  pendapatan: "income",
  "pendapatan lainnya": "income",
  beban: "expense",
  "beban lainnya": "expense",
  "depresiasi & amortisasi": "expense",
  "harga pokok penjualan": "expense",
};
const normalize = (text) => text.trim().replace(/^\*/, "").replace(/\s/g, "").toLowerCase();
const plain = (cell) =>
  typeof cell.value === "string" || typeof cell.value === "number" ? cell.text : "";

export async function readAccountWorkbook(buffer) {
  const workbook = new ExcelJS.Workbook();
  await workbook.xlsx.load(buffer);
  const candidates = workbook.worksheets.filter((sheet) => {
    const headers = sheet
      .getRow(1)
      .values.slice(1)
      .map((value) => normalize(String(value ?? "")));
    return headers.includes("nomorakun") && headers.includes("namaakun");
  });
  if (candidates.length !== 1)
    throw new WorkbookFormatError(
      "File harus berisi satu lembar dengan kolom NomorAkun dan NamaAkun pada baris pertama.",
    );
  const sheet = candidates[0];
  if (sheet.rowCount > 10000)
    throw new WorkbookFormatError("Jumlah baris lembar Excel terlalu banyak.");
  const headers = sheet.getRow(1).values.map((value) => normalize(String(value ?? "")));
  const column = (label) => headers.indexOf(label);
  if (
    ["namaakun", "nomorakun", "namakategori", "nomorkategori"].some(
      (label) => headers.filter((item) => item === label).length > 1,
    )
  )
    throw new WorkbookFormatError("Nama kolom Excel tidak boleh berulang.");
  const stack = [];
  const groups = new Set();
  const rows = [];
  sheet.eachRow((line, sourceRow) => {
    if (sourceRow === 1) return;
    const nameCell = line.getCell(column("namaakun"));
    const numberCell = line.getCell(column("nomorakun"));
    if (nameCell.value == null && numberCell.value == null) return;
    const nameText = plain(nameCell);
    // Export memakai indentasi pada nama; format indent Excel juga didukung.
    const depth = nameText.match(/^\s*/)[0].length || nameCell.alignment?.indent || 0;
    while (stack.length && stack.at(-1).depth >= depth) stack.pop();
    const parent = stack.at(-1);
    const categoryName =
      column("namakategori") > 0
        ? plain(line.getCell(column("namakategori"))).trim() || null
        : null;
    const categoryCode =
      column("nomorkategori") > 0
        ? plain(line.getCell(column("nomorkategori"))).trim() || null
        : null;
    const row = {
      sourceRow,
      accountNumber: plain(numberCell).trim(),
      name: nameText.trim(),
      categoryCode,
      categoryName,
      accountClass: categoryClasses[categoryName?.toLowerCase()] ?? null,
      parentNumber: parent?.row.accountNumber || null,
      isPosting: true,
      liquidityKind: null,
    };
    if (parent) groups.add(parent.row.sourceRow);
    stack.push({ depth, row });
    rows.push(row);
  });
  if (rows.length === 0 || rows.length > MAX_ACCOUNT_IMPORT_ROWS)
    throw new WorkbookFormatError(`File harus memuat 1–${MAX_ACCOUNT_IMPORT_ROWS} akun.`);
  for (const row of rows) row.isPosting = !groups.has(row.sourceRow);
  return rows;
}
