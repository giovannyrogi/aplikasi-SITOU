import { financeAccountsRequest } from "@/lib/finance/accounts/http";
export async function PATCH(request, { params }) {
  return financeAccountsRequest(request, "update", (await params).id);
}
export async function DELETE(request, { params }) {
  return financeAccountsRequest(request, "delete", (await params).id);
}
