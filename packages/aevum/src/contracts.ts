import { parseAbi, type Address } from "viem";

/** tUSD8 on Aevum testnet: a USDC-style token (FiatTokenV2) with 6 decimals, EIP-2612 and EIP-3009. */
export const TUSD8_ADDRESS: Address = "0x456569838f1d43009A91ebA4263147Afd7233483";
export const TUSD8_DECIMALS = 6;

/** EIP-712 domain of tUSD8. MockUSD8 (local) uses the same name and version. */
export function tusd8Domain(chainId: number, verifyingContract: Address) {
  return { name: "tUSD8", version: "2", chainId, verifyingContract } as const;
}

export const erc20Abi = parseAbi([
  "function name() view returns (string)",
  "function symbol() view returns (string)",
  "function decimals() view returns (uint8)",
  "function balanceOf(address) view returns (uint256)",
  "function allowance(address owner, address spender) view returns (uint256)",
  "function approve(address spender, uint256 amount) returns (bool)",
  "function transfer(address to, uint256 amount) returns (bool)",
  "event Transfer(address indexed from, address indexed to, uint256 value)",
]);

export const eip3009Abi = parseAbi([
  "function authorizationState(address authorizer, bytes32 nonce) view returns (bool)",
  "function transferWithAuthorization(address from, address to, uint256 value, uint256 validAfter, uint256 validBefore, bytes32 nonce, uint8 v, bytes32 r, bytes32 s)",
  "function receiveWithAuthorization(address from, address to, uint256 value, uint256 validAfter, uint256 validBefore, bytes32 nonce, uint8 v, bytes32 r, bytes32 s)",
]);

/** ABI of contracts/src/Checkout.sol. */
export const checkoutAbi = parseAbi([
  "function token() view returns (address)",
  "function merchant() view returns (address)",
  "function pay(bytes32 orderId, uint256 amount)",
  "function payWithAuthorization(bytes32 orderId, address from, uint256 amount, uint256 validAfter, uint256 validBefore, uint8 v, bytes32 r, bytes32 s)",
  "function authorizationNonce(bytes32 orderId) view returns (bytes32)",
  "function isPaid(bytes32 orderId) view returns (bool)",
  "function paymentOf(bytes32 orderId) view returns ((address payer, uint64 paidAt, uint256 amount))",
  "event Paid(bytes32 indexed orderId, address indexed payer, uint256 amount)",
  "error AlreadyPaid(bytes32 orderId)",
  "error ZeroAmount()",
  "error ZeroAddress()",
]);

/** ABI of contracts/src/AgentAllowance.sol (AgentPay). */
export const allowanceAbi = parseAbi([
  "function token() view returns (address)",
  "function nextGrantId() view returns (uint256)",
  "function createGrant(address agent, uint256 perPaymentCap, uint256 totalCap, uint64 expiresAt, address[] payees) returns (uint256 grantId)",
  "function addPayee(uint256 grantId, address payee)",
  "function removePayee(uint256 grantId, address payee)",
  "function revokeGrant(uint256 grantId)",
  "function createInvoice(uint256 grantId, bytes32 orderId, address payee, uint256 amount, string memo)",
  "function payInvoice(uint256 grantId, bytes32 orderId)",
  "function payInvoiceWithAuthorization(uint256 grantId, bytes32 orderId, (uint256 validAfter, uint256 validBefore, uint8 v, bytes32 r, bytes32 s) auth)",
  "function authorizationNonce(uint256 grantId, bytes32 orderId) view returns (bytes32)",
  "function grantOf(uint256 grantId) view returns ((address owner, address agent, uint256 perPaymentCap, uint256 totalCap, uint256 spent, uint64 expiresAt, bool revoked))",
  "function grantPayees(uint256 grantId) view returns (address[])",
  "function isPayee(uint256 grantId, address payee) view returns (bool)",
  "function invoiceOf(uint256 grantId, bytes32 orderId) view returns ((address payee, uint256 amount, uint64 createdAt, bool paid, address paidBy, uint64 paidAt))",
  "function remaining(uint256 grantId) view returns (uint256)",
  "function isActive(uint256 grantId) view returns (bool)",
  "event GrantCreated(uint256 indexed grantId, address indexed owner, address indexed agent, uint256 perPaymentCap, uint256 totalCap, uint64 expiresAt)",
  "event PayeeAdded(uint256 indexed grantId, address indexed payee)",
  "event PayeeRemoved(uint256 indexed grantId, address indexed payee)",
  "event GrantRevoked(uint256 indexed grantId, address indexed owner)",
  "event InvoiceCreated(uint256 indexed grantId, bytes32 indexed orderId, address indexed payee, uint256 amount, string memo)",
  "event InvoicePaid(uint256 indexed grantId, bytes32 indexed orderId, address indexed payer, address agent, address payee, uint256 amount)",
]);
