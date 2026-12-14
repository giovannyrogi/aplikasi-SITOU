import { financeAccountsRequest } from "@/lib/finance/accounts/http";
export const GET = (request) => financeAccountsRequest(request, "list");
export const POST = (request) => financeAccountsRequest(request, "create");
