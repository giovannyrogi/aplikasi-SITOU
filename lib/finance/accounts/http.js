import { requireAuthenticatedUser } from "@/app/utils/auth";
import { parseMultipartToPrivateTemp } from "@/lib/api/multipart";
import { scanUploadBuffer } from "@/lib/files/malwareScanner";
import { inspectEmployeeWorkbook } from "@/lib/employees/importPackage";
import {
  errorResponse,
  getRequestId,
  handleRouteError,
  readJson,
  ServiceError,
  successResponse,
  validateMutationRequest,
} from "@/lib/api/routeHelpers";
import {
  accountDelete,
  accountEdit,
  accountFilters,
  accountId,
  accountImportInput,
  accountInput,
} from "./schema.mjs";
import { authorizeFinanceAccounts } from "./policy";
import { importFinanceAccounts, listFinanceAccounts, saveFinanceAccount } from "./service";
import { readAccountWorkbook } from "./workbook.mjs";

const MB = 1024 * 1024;
const jsonActions = {
  create: accountInput,
  update: accountEdit,
  delete: accountDelete,
  import: accountImportInput,
};
export async function financeAccountsRequest(request, action, id) {
  const requestId = getRequestId(request);
  let form;
  try {
    const { user, response } = await requireAuthenticatedUser();
    if (response) return response;
    const query = new URL(request.url).searchParams;
    const requested = query.get("organizationId");
    if (requested !== null && !accountId.safeParse(requested).success)
      return errorResponse("INVALID_ORGANIZATION", "Organisasi tidak valid.", 400, requestId, {
        organizationId: "Pilih organisasi yang tersedia.",
      });
    if (action === "list") {
      const filters = accountFilters.safeParse(Object.fromEntries(query));
      if (!filters.success)
        return errorResponse("INVALID_FILTER", "Filter bagan akun tidak valid.", 400, requestId);
      return successResponse(await listFinanceAccounts(user, requested, filters.data));
    }
    if (id !== undefined && !accountId.safeParse(id).success)
      return errorResponse("INVALID_ACCOUNT", "Akun tidak valid.", 400, requestId);
    const rejected = await validateMutationRequest(
      request,
      user.id,
      requestId,
      action === "preview"
        ? { maxBytes: 2 * MB + 65536, rateLimitAction: "finance.accounts.preview", maxRequests: 15 }
        : {
            maxBytes: action === "import" ? 256 * 1024 : undefined,
            rateLimitAction: `finance.accounts.${action}`,
          },
    );
    if (rejected) return rejected;

    if (action === "preview") {
      const { canManage } = await authorizeFinanceAccounts(user, requested);
      if (!canManage)
        throw new ServiceError(
          "FINANCE_FORBIDDEN",
          "Akun Anda hanya dapat melihat Bagan Akun.",
          403,
        );
      form = await parseMultipartToPrivateTemp(request);
      const file = form.get("file");
      if (
        [...form.keys()].some((key) => key !== "file") ||
        form.getAll("file").length !== 1 ||
        !file?.arrayBuffer
      )
        throw new ServiceError("FILE_REQUIRED", "Pilih satu file Excel .xlsx.", 400);
      if (file.size > 2 * MB)
        throw new ServiceError("FILE_SIZE_INVALID", "Ukuran file Excel maksimal 2 MB.", 413);
      const buffer = Buffer.from(await file.arrayBuffer());
      await inspectEmployeeWorkbook(buffer);
      const scan = await scanUploadBuffer(buffer);
      if (scan.status === "infected")
        throw new ServiceError("FILE_REJECTED", "File gagal pemeriksaan keamanan.", 422);
      if (!["clean", "legacy_unscanned"].includes(scan.status))
        throw new ServiceError(
          "FILE_SCAN_UNAVAILABLE",
          "Pemeriksaan file belum tersedia. Coba kembali nanti.",
          503,
        );
      let rows;
      try {
        rows = await readAccountWorkbook(buffer);
      } catch (error) {
        if (error.name === "WorkbookFormatError")
          throw new ServiceError("WORKBOOK_INVALID", error.message, 400);
        throw new ServiceError(
          "WORKBOOK_INVALID",
          "Isi workbook Excel tidak bisa dibaca. Periksa format file.",
          400,
        );
      }
      return successResponse(
        { rows },
        { message: "Periksa daftar dan hubungan akun sebelum menyimpan." },
      );
    }

    const parsed = await readJson(request, jsonActions[action], requestId);
    if (parsed.response) return parsed.response;
    if (action === "import") {
      const result = await importFinanceAccounts({
        actor: user,
        requested,
        rows: parsed.data.rows,
        requestId,
      });
      return successResponse(result, {
        message: `${result.added} akun ditambahkan, ${result.skipped} akun sudah sama.`,
      });
    }
    const result = await saveFinanceAccount({
      actor: user,
      requested,
      id,
      version: parsed.data.version,
      requestId,
      input: action === "create" ? parsed.data : parsed.data.input,
    });
    return successResponse(result, {
      status: action === "create" ? 201 : 200,
      message: action === "delete" ? "Akun dihapus." : "Akun disimpan.",
    });
  } catch (error) {
    return handleRouteError("finance.accounts", error, requestId);
  } finally {
    await form?.cleanup?.();
  }
}
