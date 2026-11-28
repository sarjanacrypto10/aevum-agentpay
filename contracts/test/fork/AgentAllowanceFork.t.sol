// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AgentAllowance} from "../../src/AgentAllowance.sol";

interface ITUSD8 is IERC20 {
    function DOMAIN_SEPARATOR() external view returns (bytes32);
}

/// @notice Runs AgentAllowance against the REAL tUSD8 on a local fork of Aevum testnet.
///         No funds needed: `deal` writes a balance into the fork only.
///         Run with: make test-fork (needs the RPC https://rpc-test.qday.info).
contract AgentAllowanceForkTest is Test {
    ITUSD8 constant TUSD8 = ITUSD8(0x456569838f1d43009A91ebA4263147Afd7233483);

    AgentAllowance allowance;
    address owner = makeAddr("owner");
    address agent = makeAddr("agent");
    address payee = makeAddr("payee");

    bytes32 constant INV1 = keccak256("fork-invoice-1");

    function setUp() public {
        allowance = new AgentAllowance(TUSD8);
        deal(address(TUSD8), owner, 100e6);
        vm.prank(owner);
        TUSD8.approve(address(allowance), 25e6);
    }

    function test_fork_grantAndPay() public {
        address[] memory payees = new address[](1);
        payees[0] = payee;
        vm.prank(owner);
        uint256 grantId =
            allowance.createGrant(agent, 10e6, 25e6, uint64(block.timestamp + 7 days), payees);
        vm.prank(owner);
        allowance.createInvoice(grantId, INV1, payee, 5e6, "fork test invoice");
        vm.prank(agent);
        allowance.payInvoice(grantId, INV1);

        assertEq(TUSD8.balanceOf(payee), 5e6);
        assertEq(allowance.grantOf(grantId).spent, 5e6);
        assertTrue(allowance.invoiceOf(grantId, INV1).paid);
    }

    function test_fork_realTusd8_domain() public view {
        assertEq(block.chainid, 44005, "run with --fork-url aevum");
        bytes32 expected = keccak256(
            abi.encode(
                keccak256(
                    "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
                ),
                keccak256("tUSD8"),
                keccak256("2"),
                uint256(44005),
                address(TUSD8)
            )
        );
        assertEq(TUSD8.DOMAIN_SEPARATOR(), expected);
    }
}
