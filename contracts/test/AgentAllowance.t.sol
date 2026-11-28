// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AgentAllowance} from "../src/AgentAllowance.sol";
import {MockUSD8} from "../src/mocks/MockUSD8.sol";
import {Signing} from "./Signing.sol";

contract AgentAllowanceTest is Test {
    MockUSD8 token;
    AgentAllowance allowance;

    address owner;
    uint256 ownerKey;
    address agent = makeAddr("agent");
    address payee1 = makeAddr("payee1");
    address payee2 = makeAddr("payee2");
    address stranger = makeAddr("stranger");
    address relayer = makeAddr("relayer");

    bytes32 constant INV1 = keccak256("invoice-1");
    bytes32 constant INV2 = keccak256("invoice-2");
    uint256 constant PER_CAP = 10e6; // 10 tUSD8 per payment
    uint256 constant TOTAL_CAP = 25e6; // 25 tUSD8 total

    function setUp() public {
        (owner, ownerKey) = makeAddrAndKey("owner");
        token = new MockUSD8();
        allowance = new AgentAllowance(IERC20(address(token)));
        token.mint(owner, 1_000e6);
        vm.prank(owner);
        token.approve(address(allowance), TOTAL_CAP);
    }

    function _grant() internal returns (uint256 grantId) {
        address[] memory payees = new address[](2);
        payees[0] = payee1;
        payees[1] = payee2;
        vm.prank(owner);
        grantId = allowance.createGrant(agent, PER_CAP, TOTAL_CAP, uint64(block.timestamp + 7 days), payees);
    }

    function _invoice(uint256 grantId, bytes32 orderId, address payee, uint256 amount) internal {
        vm.prank(owner);
        allowance.createInvoice(grantId, orderId, payee, amount, "test invoice");
    }

    // ---------- grants ----------

    function test_createGrant_setsFieldsAndWhitelist() public {
        uint256 grantId = _grant();
        AgentAllowance.Grant memory g = allowance.grantOf(grantId);
        assertEq(g.owner, owner);
        assertEq(g.agent, agent);
        assertEq(g.perPaymentCap, PER_CAP);
        assertEq(g.totalCap, TOTAL_CAP);
        assertEq(g.spent, 0);
        assertFalse(g.revoked);
        assertTrue(allowance.isPayee(grantId, payee1));
        assertTrue(allowance.isPayee(grantId, payee2));
        assertFalse(allowance.isPayee(grantId, stranger));
        assertTrue(allowance.isActive(grantId));
        assertEq(allowance.remaining(grantId), TOTAL_CAP);
    }

    function test_createGrant_rejectsZeroAgent() public {
        address[] memory payees = new address[](1);
        payees[0] = payee1;
        vm.prank(owner);
        vm.expectRevert(AgentAllowance.ZeroAddress.selector);
        allowance.createGrant(address(0), PER_CAP, TOTAL_CAP, uint64(block.timestamp + 1 days), payees);
    }

    function test_createGrant_rejectsPerCapAboveTotalCap() public {
        address[] memory payees = new address[](1);
        payees[0] = payee1;
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(AgentAllowance.OverPerPaymentCap.selector, TOTAL_CAP + 1, TOTAL_CAP)
        );
        allowance.createGrant(agent, TOTAL_CAP + 1, TOTAL_CAP, uint64(block.timestamp + 1 days), payees);
    }

    function test_createGrant_rejectsExpired() public {
        address[] memory payees = new address[](1);
        payees[0] = payee1;
        vm.prank(owner);
        vm.expectRevert(AgentAllowance.ExpiredGrant.selector);
        allowance.createGrant(agent, PER_CAP, TOTAL_CAP, uint64(block.timestamp), payees);
    }

    function test_createGrant_rejectsEmptyPayees() public {
        address[] memory payees = new address[](0);
        vm.prank(owner);
        vm.expectRevert(AgentAllowance.NoPayees.selector);
        allowance.createGrant(agent, PER_CAP, TOTAL_CAP, uint64(block.timestamp + 1 days), payees);
    }

    function test_addRemovePayee() public {
        uint256 grantId = _grant();
        vm.prank(owner);
        allowance.addPayee(grantId, stranger);
        assertTrue(allowance.isPayee(grantId, stranger));
        vm.prank(owner);
        allowance.removePayee(grantId, stranger);
        assertFalse(allowance.isPayee(grantId, stranger));
    }

    function test_addPayee_rejectsNonOwner() public {
        uint256 grantId = _grant();
        vm.prank(stranger);
        vm.expectRevert(AgentAllowance.NotOwner.selector);
        allowance.addPayee(grantId, stranger);
    }

    function test_revokeGrant_blocksEverything() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        vm.prank(owner);
        allowance.revokeGrant(grantId);
        assertFalse(allowance.isActive(grantId));
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.GrantAlreadyRevoked.selector, grantId));
        allowance.payInvoice(grantId, INV1);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.GrantAlreadyRevoked.selector, grantId));
        allowance.createInvoice(grantId, INV2, payee1, 5e6, "too late");
    }

    function test_revokeGrant_rejectsNonOwner() public {
        uint256 grantId = _grant();
        vm.prank(agent);
        vm.expectRevert(AgentAllowance.NotOwner.selector);
        allowance.revokeGrant(grantId);
    }

    // ---------- invoices ----------

    function test_createInvoice_rejectsNonWhitelistedPayee() public {
        uint256 grantId = _grant();
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.PayeeNotWhitelisted.selector, stranger));
        allowance.createInvoice(grantId, INV1, stranger, 5e6, "nope");
    }

    function test_createInvoice_rejectsOverPerPaymentCap() public {
        uint256 grantId = _grant();
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(AgentAllowance.OverPerPaymentCap.selector, PER_CAP + 1, PER_CAP)
        );
        allowance.createInvoice(grantId, INV1, payee1, PER_CAP + 1, "too big");
    }

    function test_createInvoice_rejectsDuplicateOrderId() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.InvoiceAlreadyExists.selector, INV1));
        allowance.createInvoice(grantId, INV1, payee2, 5e6, "dup");
    }

    // ---------- pay (agent calls, owner approved) ----------

    function test_payInvoice_movesFundsAndRecords() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        vm.prank(agent);
        vm.expectEmit(true, true, true, true, address(allowance));
        emit AgentAllowance.InvoicePaid(grantId, INV1, owner, agent, payee1, 5e6);
        allowance.payInvoice(grantId, INV1);

        assertEq(token.balanceOf(payee1), 5e6);
        assertEq(token.balanceOf(owner), 1_000e6 - 5e6);
        assertEq(allowance.grantOf(grantId).spent, 5e6);
        assertEq(allowance.remaining(grantId), TOTAL_CAP - 5e6);
        AgentAllowance.Invoice memory inv = allowance.invoiceOf(grantId, INV1);
        assertTrue(inv.paid);
        assertEq(inv.paidBy, agent);
        assertEq(inv.paidAt, block.timestamp);
    }

    function test_payInvoice_rejectsDoublePay() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        vm.prank(agent);
        allowance.payInvoice(grantId, INV1);
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.InvoiceAlreadyPaid.selector, INV1));
        allowance.payInvoice(grantId, INV1);
    }

    function test_payInvoice_rejectsNonAgent() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        vm.prank(stranger);
        vm.expectRevert(AgentAllowance.NotAgent.selector);
        allowance.payInvoice(grantId, INV1);
        vm.prank(owner);
        vm.expectRevert(AgentAllowance.NotAgent.selector);
        allowance.payInvoice(grantId, INV1);
    }

    function test_payInvoice_rejectsOverTotalCap() public {
        // 10 + 10 + 10 = 30 > 25 total cap: the third payment must fail.
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 10e6);
        _invoice(grantId, INV2, payee2, 10e6);
        bytes32 inv3 = keccak256("invoice-3");
        _invoice(grantId, inv3, payee1, 10e6);
        vm.prank(agent);
        allowance.payInvoice(grantId, INV1);
        vm.prank(agent);
        allowance.payInvoice(grantId, INV2);
        vm.prank(agent);
        vm.expectRevert(
            abi.encodeWithSelector(AgentAllowance.OverTotalCap.selector, 20e6, 10e6, TOTAL_CAP)
        );
        allowance.payInvoice(grantId, inv3);
        // ...but a smaller invoice that fits the remaining 5 still works.
        bytes32 inv4 = keccak256("invoice-4");
        _invoice(grantId, inv4, payee2, 5e6);
        vm.prank(agent);
        allowance.payInvoice(grantId, inv4);
        assertEq(allowance.grantOf(grantId).spent, TOTAL_CAP);
    }

    function test_payInvoice_rejectsAfterExpiry() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        vm.warp(block.timestamp + 7 days);
        assertFalse(allowance.isActive(grantId));
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.GrantExpired.selector, grantId));
        allowance.payInvoice(grantId, INV1);
    }

    function test_payInvoice_rejectsRemovedPayee() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        vm.prank(owner);
        allowance.removePayee(grantId, payee1);
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.PayeeNotWhitelisted.selector, payee1));
        allowance.payInvoice(grantId, INV1);
    }

    function test_payInvoice_rejectsUnknownInvoice() public {
        uint256 grantId = _grant();
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.InvoiceNotFound.selector, INV1));
        allowance.payInvoice(grantId, INV1);
    }

    // ---------- payWithAuthorization (gasless for the owner) ----------

    function _sign(uint256 grantId, bytes32 orderId, uint256 amount, uint256 validBefore)
        internal
        view
        returns (uint8 v, bytes32 r, bytes32 s)
    {
        Signing.Auth memory a = Signing.Auth({
            from: owner,
            to: address(allowance),
            value: amount,
            validAfter: 0,
            validBefore: validBefore,
            nonce: allowance.authorizationNonce(grantId, orderId)
        });
        return Signing.signReceive(vm, ownerKey, token.DOMAIN_SEPARATOR(), a);
    }

    function test_payWithAuthorization_relayerSubmits() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(grantId, INV1, 5e6, deadline);

        vm.prank(relayer); // the owner never sends a transaction
        allowance.payInvoiceWithAuthorization(
            grantId, INV1, AgentAllowance.Authorization({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );

        assertEq(token.balanceOf(payee1), 5e6);
        assertEq(token.balanceOf(owner), 1_000e6 - 5e6);
        assertEq(token.balanceOf(address(allowance)), 0);
        assertTrue(allowance.invoiceOf(grantId, INV1).paid);
        assertEq(allowance.grantOf(grantId).spent, 5e6);
    }

    function test_payWithAuthorization_signatureBoundToGrantAndInvoice() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        _invoice(grantId, INV2, payee2, 5e6);
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(grantId, INV1, 5e6, deadline);

        // Same signature, different invoice: the nonce no longer matches.
        vm.prank(relayer);
        vm.expectRevert(MockUSD8.InvalidSignature.selector);
        allowance.payInvoiceWithAuthorization(
            grantId, INV2, AgentAllowance.Authorization({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );
    }

    function test_payWithAuthorization_cannotChangeAmount() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(grantId, INV1, 5e6, deadline);

        // A second grant with the same order id but a different amount (6): the signature was
        // bound to (grantId, INV1), so it cannot pay grantId2's invoice.
        uint256 grantId2 = _grant();
        _invoice(grantId2, INV1, payee1, 6e6);
        vm.prank(relayer);
        vm.expectRevert(MockUSD8.InvalidSignature.selector);
        allowance.payInvoiceWithAuthorization(
            grantId2, INV1, AgentAllowance.Authorization({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );
    }

    function test_payWithAuthorization_noReplay() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(grantId, INV1, 5e6, deadline);
        vm.prank(relayer);
        allowance.payInvoiceWithAuthorization(
            grantId, INV1, AgentAllowance.Authorization({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );

        // Replay: AlreadyPaid fires before the token's nonce check.
        vm.prank(relayer);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.InvoiceAlreadyPaid.selector, INV1));
        allowance.payInvoiceWithAuthorization(
            grantId, INV1, AgentAllowance.Authorization({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );
    }

    function test_payWithAuthorization_expiredSignature() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(grantId, INV1, 5e6, deadline);
        vm.warp(deadline);
        vm.prank(relayer);
        vm.expectRevert(MockUSD8.AuthorizationExpired.selector);
        allowance.payInvoiceWithAuthorization(
            grantId, INV1, AgentAllowance.Authorization({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );
    }

    function test_payWithAuthorization_respectsCapsAndRevocation() public {
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, 5e6);
        vm.prank(owner);
        allowance.revokeGrant(grantId);
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(grantId, INV1, 5e6, deadline);
        vm.prank(relayer);
        vm.expectRevert(abi.encodeWithSelector(AgentAllowance.GrantAlreadyRevoked.selector, grantId));
        allowance.payInvoiceWithAuthorization(
            grantId, INV1, AgentAllowance.Authorization({validAfter: 0, validBefore: deadline, v: v, r: r, s: s})
        );
    }

    // ---------- fuzz ----------

    function testFuzz_payInvoice(uint256 amount) public {
        amount = bound(amount, 1, PER_CAP);
        uint256 grantId = _grant();
        _invoice(grantId, INV1, payee1, amount);
        vm.prank(agent);
        allowance.payInvoice(grantId, INV1);
        assertEq(token.balanceOf(payee1), amount);
        assertEq(allowance.grantOf(grantId).spent, amount);
    }
}
