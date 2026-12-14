import { financeAccountsRequest } from "@/lib/finance/accounts/http";
export const POST = (request) => financeAccountsRequest(request, "preview");
