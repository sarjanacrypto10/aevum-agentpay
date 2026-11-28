// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice EIP-3009 (USDC-style) signed transfers. tUSD8 on Aevum implements this.
interface IERC3009 {
    function receiveWithAuthorization(
        address from,
        address to,
        uint256 value,
        uint256 validAfter,
        uint256 validBefore,
        bytes32 nonce,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) external;
}

/// @title AgentAllowance
/// @notice Let an AI agent pay your invoices — inside a scope you define, and nothing more.
///
/// An owner creates a grant for one agent: a per-payment cap, a total cap, an expiry time,
/// and a whitelist of payees. The agent may then pay invoices the owner registered, but only
/// to whitelisted payees, only up to the caps, only before expiry, and only once per invoice.
/// The owner can revoke the grant at any time. Every grant, payment and revocation is an
/// on-chain event, so the whole allowance is auditable.
///
/// Two ways to pay:
///   1. `payInvoice`: the agent calls it directly (the agent pays gas). The owner must have
///      approved this contract to pull the grant's total cap from their balance.
///   2. `payInvoiceWithAuthorization`: the owner signs an EIP-3009 message off-chain and the
///      agent (or any relayer) submits it. The owner needs no native gas at all, and the
///      signed nonce is bound to (grantId, orderId), so it cannot be replayed for another
///      invoice or another grant.
///
/// The contract never decides who gets paid or how much an invoice costs: the owner registers
/// the invoice (payee + exact amount) and the agent only executes it. The agent cannot invent
/// a payee, raise an amount, extend the expiry, or pay after revocation.
contract AgentAllowance is ReentrancyGuard {
    using SafeERC20 for IERC20;

    struct Grant {
        address owner;
        address agent;
        uint256 perPaymentCap;
        uint256 totalCap;
        uint256 spent;
        uint64 expiresAt;
        bool revoked;
    }

    struct Invoice {
        address payee;
        uint256 amount;
        uint64 createdAt;
        bool paid;
        address paidBy;
        uint64 paidAt;
    }

    IERC20 public immutable token;

    uint256 public nextGrantId;
    mapping(uint256 grantId => Grant) private _grants;
    mapping(uint256 grantId => mapping(address payee => bool)) private _payees;
    mapping(uint256 grantId => address[]) private _payeeList;
    mapping(uint256 grantId => mapping(bytes32 orderId => Invoice)) private _invoices;

    event GrantCreated(
        uint256 indexed grantId,
        address indexed owner,
        address indexed agent,
        uint256 perPaymentCap,
        uint256 totalCap,
        uint64 expiresAt
    );
    event PayeeAdded(uint256 indexed grantId, address indexed payee);
    event PayeeRemoved(uint256 indexed grantId, address indexed payee);
    event GrantRevoked(uint256 indexed grantId, address indexed owner);
    event InvoiceCreated(
        uint256 indexed grantId, bytes32 indexed orderId, address indexed payee, uint256 amount, string memo
    );
    event InvoicePaid(
        uint256 indexed grantId,
        bytes32 indexed orderId,
        address indexed payer,
        address agent,
        address payee,
        uint256 amount
    );

    error ZeroAddress();
    error ZeroAmount();
    error ZeroCap();
    error ExpiredGrant();
    error GrantNotFound();
    error NotOwner();
    error NotAgent();
    error GrantAlreadyRevoked(uint256 grantId);
    error GrantExpired(uint256 grantId);
    error PayeeNotWhitelisted(address payee);
    error PayeeAlreadyWhitelisted(address payee);
    error OverPerPaymentCap(uint256 amount, uint256 cap);
    error OverTotalCap(uint256 spent, uint256 amount, uint256 cap);
    error InvoiceAlreadyExists(bytes32 orderId);
    error InvoiceNotFound(bytes32 orderId);
    error InvoiceAlreadyPaid(bytes32 orderId);
    error NoPayees();

    constructor(IERC20 token_) {
        if (address(token_) == address(0)) revert ZeroAddress();
        token = token_;
    }

    // ---------- grants ----------

    /// @notice Create a grant for `agent`. The caller becomes the grant owner.
    function createGrant(
        address agent,
        uint256 perPaymentCap,
        uint256 totalCap,
        uint64 expiresAt,
        address[] calldata payees
    ) external returns (uint256 grantId) {
        if (agent == address(0)) revert ZeroAddress();
        if (perPaymentCap == 0 || totalCap == 0) revert ZeroCap();
        if (perPaymentCap > totalCap) revert OverPerPaymentCap(perPaymentCap, totalCap);
        if (expiresAt <= block.timestamp) revert ExpiredGrant();
        if (payees.length == 0) revert NoPayees();

        grantId = nextGrantId++;
        _grants[grantId] = Grant({
            owner: msg.sender,
            agent: agent,
            perPaymentCap: perPaymentCap,
            totalCap: totalCap,
            spent: 0,
            expiresAt: expiresAt,
            revoked: false
        });
        for (uint256 i = 0; i < payees.length; i++) {
            if (payees[i] == address(0)) revert ZeroAddress();
            _payees[grantId][payees[i]] = true;
            _payeeList[grantId].push(payees[i]);
            emit PayeeAdded(grantId, payees[i]);
        }
        emit GrantCreated(grantId, msg.sender, agent, perPaymentCap, totalCap, expiresAt);
    }

    /// @notice Add a payee to the whitelist. Owner only, grant must be active.
    function addPayee(uint256 grantId, address payee) external {
        Grant storage g = _grant(grantId);
        _onlyOwner(g);
        _requireActive(g, grantId);
        if (payee == address(0)) revert ZeroAddress();
        if (_payees[grantId][payee]) revert PayeeAlreadyWhitelisted(payee);
        _payees[grantId][payee] = true;
        _payeeList[grantId].push(payee);
        emit PayeeAdded(grantId, payee);
    }

    /// @notice Remove a payee from the whitelist. Owner only. Invoices already created for
    ///         that payee can no longer be paid (the pay check re-validates the whitelist).
    function removePayee(uint256 grantId, address payee) external {
        Grant storage g = _grant(grantId);
        _onlyOwner(g);
        _requireActive(g, grantId);
        if (!_payees[grantId][payee]) revert PayeeNotWhitelisted(payee);
        _payees[grantId][payee] = false;
        emit PayeeRemoved(grantId, payee);
    }

    /// @notice Revoke a grant immediately. Owner only. Unpaid invoices under it can never be paid.
    function revokeGrant(uint256 grantId) external {
        Grant storage g = _grant(grantId);
        _onlyOwner(g);
        if (g.revoked) revert GrantAlreadyRevoked(grantId);
        g.revoked = true;
        emit GrantRevoked(grantId, msg.sender);
    }

    // ---------- invoices ----------

    /// @notice Register an invoice the agent may pay: one `orderId`, one payee, one exact amount.
    /// @dev Owner only. The payee must be whitelisted and the amount within the per-payment cap.
    function createInvoice(uint256 grantId, bytes32 orderId, address payee, uint256 amount, string calldata memo)
        external
    {
        Grant storage g = _grant(grantId);
        _onlyOwner(g);
        _requireActive(g, grantId);
        if (payee == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        if (!_payees[grantId][payee]) revert PayeeNotWhitelisted(payee);
        if (amount > g.perPaymentCap) revert OverPerPaymentCap(amount, g.perPaymentCap);
        if (_invoices[grantId][orderId].payee != address(0)) revert InvoiceAlreadyExists(orderId);

        _invoices[grantId][orderId] = Invoice({
            payee: payee,
            amount: amount,
            createdAt: uint64(block.timestamp),
            paid: false,
            paidBy: address(0),
            paidAt: 0
        });
        emit InvoiceCreated(grantId, orderId, payee, amount, memo);
    }

    // ---------- payments ----------

    /// @notice Pay an invoice as the grant's agent. The agent pays gas; the owner must have
    ///         approved this contract to pull the funds.
    function payInvoice(uint256 grantId, bytes32 orderId) external nonReentrant {
        Grant storage g = _grant(grantId);
        _onlyAgent(g);
        Invoice storage inv = _payableInvoice(g, grantId, orderId);
        _settle(g, grantId, orderId, inv, g.owner);
        token.safeTransferFrom(g.owner, inv.payee, inv.amount);
    }

    /// @notice EIP-3009 authorization fields, packed so the payment function stays small.
    struct Authorization {
        uint256 validAfter;
        uint256 validBefore;
        uint8 v;
        bytes32 r;
        bytes32 s;
    }

    /// @notice Pay an invoice with an EIP-3009 `ReceiveWithAuthorization` signed by the owner.
    /// @dev The signed nonce must be `authorizationNonce(grantId, orderId)`. That binds the
    ///      signature to one invoice of one grant, so a relayer cannot reuse it elsewhere.
    ///      `to` in the signed message must be this contract. Anyone may submit (the agent or
    ///      a relayer); the owner needs no native gas.
    function payInvoiceWithAuthorization(uint256 grantId, bytes32 orderId, Authorization calldata auth)
        external
        nonReentrant
    {
        Grant storage g = _grant(grantId);
        Invoice storage inv = _payableInvoice(g, grantId, orderId);
        IERC3009(address(token)).receiveWithAuthorization(
            g.owner,
            address(this),
            inv.amount,
            auth.validAfter,
            auth.validBefore,
            authorizationNonce(grantId, orderId),
            auth.v,
            auth.r,
            auth.s
        );
        _settle(g, grantId, orderId, inv, g.owner);
        token.safeTransfer(inv.payee, inv.amount);
    }

    /// @notice The EIP-3009 nonce an owner must sign to pay `orderId` of `grantId` gaslessly.
    function authorizationNonce(uint256 grantId, bytes32 orderId) public view returns (bytes32) {
        return keccak256(abi.encode(address(this), grantId, orderId));
    }

    // ---------- views ----------

    function grantOf(uint256 grantId) external view returns (Grant memory) {
        return _grant(grantId);
    }

    function grantPayees(uint256 grantId) external view returns (address[] memory) {
        _grant(grantId);
        return _payeeList[grantId];
    }

    function isPayee(uint256 grantId, address payee) external view returns (bool) {
        _grant(grantId);
        return _payees[grantId][payee];
    }

    function invoiceOf(uint256 grantId, bytes32 orderId) external view returns (Invoice memory) {
        _grant(grantId);
        return _invoices[grantId][orderId];
    }

    function remaining(uint256 grantId) external view returns (uint256) {
        Grant storage g = _grant(grantId);
        return g.totalCap - g.spent;
    }

    function isActive(uint256 grantId) external view returns (bool) {
        Grant storage g = _grant(grantId);
        return !g.revoked && block.timestamp < g.expiresAt;
    }

    // ---------- internals ----------

    function _grant(uint256 grantId) private view returns (Grant storage g) {
        g = _grants[grantId];
        if (g.owner == address(0)) revert GrantNotFound();
    }

    function _onlyOwner(Grant storage g) private view {
        if (msg.sender != g.owner) revert NotOwner();
    }

    function _onlyAgent(Grant storage g) private view {
        if (msg.sender != g.agent) revert NotAgent();
    }

    function _requireActive(Grant storage g, uint256 grantId) private view {
        if (g.revoked) revert GrantAlreadyRevoked(grantId);
        if (block.timestamp >= g.expiresAt) revert GrantExpired(grantId);
    }

    /// @dev Shared pre-payment checks for both payment paths. Returns the invoice to settle.
    function _payableInvoice(Grant storage g, uint256 grantId, bytes32 orderId)
        private
        view
        returns (Invoice storage inv)
    {
        _requireActive(g, grantId);
        inv = _invoices[grantId][orderId];
        if (inv.payee == address(0)) revert InvoiceNotFound(orderId);
        if (inv.paid) revert InvoiceAlreadyPaid(orderId);
        if (!_payees[grantId][inv.payee]) revert PayeeNotWhitelisted(inv.payee);
        if (inv.amount > g.perPaymentCap) revert OverPerPaymentCap(inv.amount, g.perPaymentCap);
        if (g.spent + inv.amount > g.totalCap) revert OverTotalCap(g.spent, inv.amount, g.totalCap);
    }

    /// @dev Mark the invoice paid and bump `spent` BEFORE any token movement. Emits InvoicePaid.
    function _settle(Grant storage g, uint256 grantId, bytes32 orderId, Invoice storage inv, address payer)
        private
    {
        inv.paid = true;
        inv.paidBy = msg.sender;
        inv.paidAt = uint64(block.timestamp);
        g.spent += inv.amount;
        emit InvoicePaid(grantId, orderId, payer, msg.sender, inv.payee, inv.amount);
    }
}
