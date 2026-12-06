// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title PolicyBidERC7930
/// @notice Helpers to encode ERC-7930 interoperable addresses and format ENSIP-25 / ENSIP-28 record keys.
library PolicyBidERC7930 {
    bytes16 private constant HEX_DIGITS = "0123456789abcdef";

    /// @notice Encodes an EVM chain ID and 20-byte address into ERC-7930 binary format, returned as lowercase 0x-prefixed hex.
    function encodeInteroperableAddressHex(uint256 chainId, address account) internal pure returns (string memory) {
        bytes memory chainRef = _toMinimalBigEndian(chainId);
        bytes memory raw = abi.encodePacked(
            bytes2(0x0001),
            bytes2(0x0000),
            uint8(chainRef.length),
            chainRef,
            uint8(20),
            account
        );
        return _toHexString(raw);
    }

    /// @notice Encodes an EVM chain ID into chain-only ERC-7930 binary format (0-length address), returned as lowercase 0x-prefixed hex.
    function encodeInteroperableChainHex(uint256 chainId) internal pure returns (string memory) {
        bytes memory chainRef = _toMinimalBigEndian(chainId);
        bytes memory raw = abi.encodePacked(
            bytes2(0x0001),
            bytes2(0x0000),
            uint8(chainRef.length),
            chainRef,
            uint8(0)
        );
        return _toHexString(raw);
    }

    /// @notice Formats an ENSIP-25 agent registration text key: `agent-registration[<erc7930>][<agentId>]`.
    function ensip25TextKey(uint256 chainId, address registry, uint256 agentId) internal pure returns (string memory) {
        return string.concat(
            "agent-registration[",
            encodeInteroperableAddressHex(chainId, registry),
            "][",
            _uintToString(agentId),
            "]"
        );
    }

    /// @notice Formats an ENSIP-28 owned account data key: `account[<erc7930Chain>][<index>]`.
    function ensip28DataKey(uint256 chainId, uint256 index) internal pure returns (string memory) {
        return string.concat(
            "account[",
            encodeInteroperableChainHex(chainId),
            "][",
            _uintToString(index),
            "]"
        );
    }

    function _toMinimalBigEndian(uint256 value) private pure returns (bytes memory out) {
        if (value == 0) return new bytes(0);
        uint256 temp = value;
        uint256 len;
        while (temp != 0) {
            unchecked {
                ++len;
                temp >>= 8;
            }
        }
        out = new bytes(len);
        for (uint256 i = len; i > 0; --i) {
            out[i - 1] = bytes1(uint8(value & 0xff));
            value >>= 8;
        }
    }

    function _toHexString(bytes memory data) private pure returns (string memory) {
        bytes memory buf = new bytes(2 + data.length * 2);
        buf[0] = "0";
        buf[1] = "x";
        for (uint256 i = 0; i < data.length; ++i) {
            uint8 b = uint8(data[i]);
            buf[2 + i * 2] = HEX_DIGITS[b >> 4];
            buf[3 + i * 2] = HEX_DIGITS[b & 0x0f];
        }
        return string(buf);
    }

    function _uintToString(uint256 value) private pure returns (string memory) {
        if (value == 0) return "0";
        uint256 temp = value;
        uint256 digits;
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits--;
            buffer[digits] = bytes1(uint8(48 + (value % 10)));
            value /= 10;
        }
        return string(buffer);
    }
}
