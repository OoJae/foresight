// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title LabToken
/// @notice An 18-decimal ERC-20 for the Foresight replay lab (tWETH, mwstETH, mweETH on Base Sepolia). It is a MOCK:
/// it has no value and is minted by the lab's driver. Every transfer, including a mint, must be between allowlisted
/// addresses (Morpho, the lab vaults and their adapters, the TapeDriver, the WithdrawProbe and the owner), so nobody
/// outside the lab can hold the token, and therefore nobody outside it can supply to, borrow from, repay or flash-loan
/// the clone markets, or deposit into the lab vaults (docs/lab.md, "Lock-down").
/// What the allowlist does NOT stop: zero-asset VaultV2 exits. `vault.withdraw(0, address(vault), anyone)` (and a
/// zero-asset `forceDeallocate`) moves no balance (`_move(vault, vault, 0)` has an allowlisted address at both ends),
/// burns no share and passes VaultV2's own gates, yet emits the vault's `Withdraw` event, which every arm's team RR
/// subscribes to and pays a reaction for (then drops it as below `minFlowAssets`). An outsider can therefore drain an
/// RR's lREACT and put it in debt. That is bounded operationally, not by this token: RR balances with headroom,
/// burn-rate and debt alerts (ops/health.ts), and the `revive()` / `rrCall(resume)` runbooks (docs/operations.md).
/// @dev The allowlist is checked on both ends of every movement of balance. Approvals are unrestricted: an approval
/// moves nothing. Burning is not supported; nothing in the lab needs it.
contract LabToken {
    string public name;
    string public symbol;
    uint8 public constant decimals = 18;
    uint256 public totalSupply;

    address public owner;
    address public pendingOwner;

    mapping(address account => uint256) public balanceOf;
    mapping(address account => mapping(address spender => uint256)) public allowance;
    /// @notice Addresses that may send or receive the token.
    mapping(address account => bool) public isAllowed;
    /// @notice Addresses that may mint (the TapeDriver; the owner always may).
    mapping(address account => bool) public isMinter;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    event AllowedSet(address indexed account, bool allowed);
    event MinterSet(address indexed account, bool minter);
    event OwnershipTransferStarted(address indexed newOwner);
    event OwnershipTransferred(address indexed newOwner);

    error Unauthorized();
    /// @notice `account` is not on the allowlist.
    error NotAllowed(address account);
    error InsufficientBalance();
    error InsufficientAllowance();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @param name_ Name and symbol, e.g. "tWETH".
    /// @param owner_ Administrator of the allowlist and the minters; allowlisted from the start.
    constructor(string memory name_, address owner_) {
        name = name_;
        symbol = name_;
        owner = owner_;
        isAllowed[owner_] = true;
        emit OwnershipTransferred(owner_);
        emit AllowedSet(owner_, true);
    }

    /* ERC-20 */

    function transfer(address to, uint256 amount) external returns (bool) {
        _move(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < amount) revert InsufficientAllowance();
            allowance[from][msg.sender] = allowed - amount;
        }
        _move(from, to, amount);
        return true;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    /* MINT */

    /// @notice Mints `amount` to an allowlisted `to`. Minters and the owner only.
    function mint(address to, uint256 amount) external {
        if (msg.sender != owner && !isMinter[msg.sender]) revert Unauthorized();
        if (!isAllowed[to]) revert NotAllowed(to);
        totalSupply += amount;
        unchecked {
            balanceOf[to] += amount; // bounded by totalSupply
        }
        emit Transfer(address(0), to, amount);
    }

    /* OWNER */

    function setAllowed(address account, bool allowed) external onlyOwner {
        isAllowed[account] = allowed;
        emit AllowedSet(account, allowed);
    }

    /// @notice Allowlists every address in `accounts` (deployment convenience).
    function setAllowedBatch(address[] calldata accounts) external onlyOwner {
        for (uint256 i; i < accounts.length; ++i) {
            isAllowed[accounts[i]] = true;
            emit AllowedSet(accounts[i], true);
        }
    }

    function setMinter(address account, bool minter) external onlyOwner {
        isMinter[account] = minter;
        emit MinterSet(account, minter);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(newOwner);
    }

    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert Unauthorized();
        owner = msg.sender;
        pendingOwner = address(0);
        emit OwnershipTransferred(msg.sender);
    }

    /* INTERNAL */

    function _move(address from, address to, uint256 amount) internal {
        if (!isAllowed[from]) revert NotAllowed(from);
        if (!isAllowed[to]) revert NotAllowed(to);
        uint256 bal = balanceOf[from];
        if (bal < amount) revert InsufficientBalance();
        unchecked {
            balanceOf[from] = bal - amount;
            balanceOf[to] += amount; // bounded by totalSupply
        }
        emit Transfer(from, to, amount);
    }
}
