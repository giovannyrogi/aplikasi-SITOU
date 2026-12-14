import { normalizeRequestError, readApiResponse } from "@/lib/api/clientError";

export async function requestAccounts(
  organizationId,
  { path = "", method = "GET", payload, filters, signal } = {},
) {
  const params = new URLSearchParams(filters);
  if (organizationId) params.set("organizationId", organizationId);
  try {
    return await readApiResponse(
      await fetch(`/api/finance/accounts${path}?${params}`, {
        method,
        cache: "no-store",
        signal: signal
          ? AbortSignal.any([signal, AbortSignal.timeout(45000)])
          : AbortSignal.timeout(45000),
        ...(payload instanceof FormData
          ? { body: payload }
          : payload
            ? {
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify(payload),
              }
            : {}),
      }),
    );
  } catch (error) {
    throw normalizeRequestError(error, "Tidak dapat terhubung. Coba kembali.");
  }
}
