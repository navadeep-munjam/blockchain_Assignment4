// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 *  Three-Player Lottery (Alice, Bob, Oscar)
 * - Commit–reveal randomness (XOR of secrets)
 * - Each deposits 0.01 ETH
 * - Deadlines for commit and reveal phases
 * - Non-revealers forfeit their stake
 * - Pull-over-push withdraw pattern
 */

contract ThreePlayerLottery {
    uint256 public constant TICKET_PRICE = 0.01 ether;

    enum Phase { COMMIT, REVEAL, FINISHED, REFUNDABLE }
    Phase public phase;

    uint256 public commitDeadline;
    uint256 public revealDeadline;

    struct Player {
        address addr;
        bool committed;
        bytes32 commitment;
        bool revealed;
        uint256 revealedValue;
        uint256 balanceClaimable;
    }

    mapping(address => Player) public players;
    address[] public playerList;

    uint256 public totalStaked;
    address public winner;

    // Events
    event Committed(address indexed player, bytes32 commitment);
    event Revealed(address indexed player, uint256 secret);
    event WinnerSelected(address indexed winner, uint256 seed);
    event RefundsEnabled();
    event Withdrawn(address indexed to, uint256 amount);

    modifier onlyPlayers() {
        require(players[msg.sender].addr == msg.sender, "Not a valid player");
        _;
    }

    constructor(address alice, address bob, address oscar, uint256 commitDuration, uint256 revealDuration) {
        require(alice != bob && alice != oscar && bob != oscar, "Addresses must differ");
        require(alice != address(0) && bob != address(0) && oscar != address(0), "Zero address");

        players[alice] = Player(alice, false, 0x0, false, 0, 0);
        players[bob]   = Player(bob,   false, 0x0, false, 0, 0);
        players[oscar] = Player(oscar, false, 0x0, false, 0, 0);

        playerList.push(alice);
        playerList.push(bob);
        playerList.push(oscar);

        phase = Phase.COMMIT;
        commitDeadline = block.timestamp + commitDuration;
        revealDeadline = commitDeadline + revealDuration;
    }

    // -------- Commit Phase --------
    function commit(bytes32 commitment) external payable onlyPlayers {
        require(phase == Phase.COMMIT, "Not commit phase");
        require(block.timestamp <= commitDeadline, "Commit ended");
        require(msg.value == TICKET_PRICE, "Send exact ticket price");

        Player storage p = players[msg.sender];
        require(!p.committed, "Already committed");

        p.commitment = commitment;
        p.committed = true;
        totalStaked += msg.value;

        emit Committed(msg.sender, commitment);

        if (_allCommitted()) {
            phase = Phase.REVEAL;
        }
    }

    // -------- Reveal Phase --------
    function reveal(uint256 secret, string calldata salt) external onlyPlayers {
        if (phase == Phase.COMMIT && block.timestamp > commitDeadline) {
            phase = Phase.REVEAL;
        }

        require(phase == Phase.REVEAL, "Not reveal phase");
        require(block.timestamp <= revealDeadline, "Reveal ended");

        Player storage p = players[msg.sender];
        require(p.committed, "Did not commit");
        require(!p.revealed, "Already revealed");

        require(keccak256(abi.encodePacked(secret, salt)) == p.commitment, "Bad reveal");

        p.revealed = true;
        p.revealedValue = secret;

        emit Revealed(msg.sender, secret);

        if (_allRevealed()) {
            _selectWinner();
        }
    }

    // -------- Finalize (after reveal deadline) --------
    function finalize() external {
        if (phase == Phase.COMMIT && block.timestamp > commitDeadline) {
            phase = Phase.REVEAL;
        }

        require(phase == Phase.REVEAL, "Not reveal phase");
        require(block.timestamp > revealDeadline, "Reveal still active");

        if (_allRevealed()) {
            _selectWinner();
            return;
        }

        // Handle non-revealers: forfeit their deposits
        uint8 revealedCount = 0;
        for (uint i = 0; i < playerList.length; i++) {
            if (players[playerList[i]].revealed) {
                revealedCount++;
            }
        }

        if (revealedCount == 0) {
            // Refund to all committers
            for (uint i = 0; i < playerList.length; i++) {
                if (players[playerList[i]].committed) {
                    players[playerList[i]].balanceClaimable += TICKET_PRICE;
                }
            }
            phase = Phase.REFUNDABLE;
            emit RefundsEnabled();
            return;
        }

        uint256 share = totalStaked / revealedCount;
        for (uint i = 0; i < playerList.length; i++) {
            if (players[playerList[i]].revealed) {
                players[playerList[i]].balanceClaimable += share;
            }
        }
        phase = Phase.FINISHED;
    }

    // -------- Internal winner selection --------
    function _selectWinner() internal {
        uint256 combined = 0;
        for (uint i = 0; i < playerList.length; i++) {
            combined ^= players[playerList[i]].revealedValue;
        }

        uint256 idx = combined % playerList.length;
        winner = playerList[idx];

        players[winner].balanceClaimable += totalStaked;
        phase = Phase.FINISHED;

        emit WinnerSelected(winner, combined);
    }

    // -------- Withdraw pattern --------
    function withdraw() external onlyPlayers {
        uint256 amount = players[msg.sender].balanceClaimable;
        require(amount > 0, "Nothing to withdraw");
        players[msg.sender].balanceClaimable = 0;
        (bool ok, ) = msg.sender.call{value: amount}("");
        require(ok, "Withdraw failed");
        emit Withdrawn(msg.sender, amount);
    }

    // -------- Helpers --------
    function _allCommitted() internal view returns (bool) {
        for (uint i = 0; i < playerList.length; i++) {
            if (!players[playerList[i]].committed) return false;
        }
        return true;
    }

    function _allRevealed() internal view returns (bool) {
        for (uint i = 0; i < playerList.length; i++) {
            if (!players[playerList[i]].revealed) return false;
        }
        return true;
    }

    function getPlayer(address who) external view returns (
        bool committed,
        bytes32 commitment,
        bool revealed,
        uint256 revealedValue,
        uint256 balanceClaimable
    ) {
        Player storage p = players[who];
        return (p.committed, p.commitment, p.revealed, p.revealedValue, p.balanceClaimable);
    }
}

