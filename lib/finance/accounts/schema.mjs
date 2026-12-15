import { z } from "zod";

export const accountClasses = {
  asset: "Aset",
  liability: "Kewajiban",
  equity: "Ekuitas",
  income: "Pendapatan",
  expense: "Beban",
};
export const accountId = z
  .string()
  .regex(/^[1-9]\d{0,18}$/, "ID akun tidak valid.")
  .refine((value) => value.length < 19 || value <= "9223372036854775807", "ID akun tidak valid.");
const accountNumber = z.string().trim().min(1, "Isi nomor akun.").max(50);
const fields = {
  accountNumber,
  name: z.string().trim().min(1, "Isi nama akun.").max(250),
  categoryCode: z.string().trim().max(50).nullable().default(null),
  categoryName: z.string().trim().max(150).nullable().default(null),
  accountClass: z.enum(Object.keys(accountClasses), { error: "Pilih jenis akun." }),
  isPosting: z.boolean(),
  liquidityKind: z.enum(["cash", "bank"]).nullable().default(null),
};
function validateLiquidity(value, context) {
  if (value.liquidityKind && (!value.isPosting || value.accountClass !== "asset"))
    context.addIssue({
      code: "custom",
      path: ["liquidityKind"],
      message: "Kas atau bank hanya dapat ditetapkan pada akun pencatatan berjenis aset.",
    });
}
export const accountInput = z
  .strictObject({
    ...fields,
    description: z.string().trim().max(1000).nullable().default(null),
    parentAccountId: accountId.nullable().default(null),
    isActive: z.boolean().default(true),
  })
  .superRefine(validateLiquidity);
const version = z.iso.datetime({ offset: true });
export const accountEdit = z.strictObject({ input: accountInput, version });
export const accountDelete = z.strictObject({ version });
export const accountFilters = z.object({
  search: z.string().trim().max(150).default(""),
  status: z.enum(["all", "active", "inactive"]).default("all"),
  accountClass: z.enum(["all", ...Object.keys(accountClasses)]).default("all"),
});
export const MAX_ACCOUNT_IMPORT_ROWS = 300;
export const accountImportRow = z
  .strictObject({
    ...fields,
    sourceRow: z.number().int().min(2).max(10000),
    parentNumber: accountNumber.nullable(),
  })
  .superRefine(validateLiquidity);
export const accountImportInput = z.strictObject({
  rows: z.array(accountImportRow).min(1).max(MAX_ACCOUNT_IMPORT_ROWS),
});
export const accountKey = (number) => number.trim().toLowerCase();
