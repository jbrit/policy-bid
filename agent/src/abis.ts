import { parseAbi } from "viem";

export const basicFactoryAbi = parseAbi([
  "function isClone(address a) external view returns (bool)",
  "function implementation() external view returns (address)"
]);

export const basicAccountAbi = [
  {
    type: "function",
    name: "owner",
    stateMutability: "view",
    inputs: [],
    outputs: [{ name: "", type: "address" }]
  },
  {
    type: "function",
    name: "getTimeLockPeriod",
    stateMutability: "view",
    inputs: [],
    outputs: [{ name: "", type: "uint256" }]
  },
  {
    type: "function",
    name: "getPendingTransactions",
    stateMutability: "view",
    inputs: [],
    outputs: [{ name: "", type: "uint256[]" }]
  },
  {
    type: "function",
    name: "getTransactionCount",
    stateMutability: "view",
    inputs: [],
    outputs: [{ name: "", type: "uint256" }]
  },
  {
    type: "function",
    name: "getTransaction",
    stateMutability: "view",
    inputs: [{ name: "txId", type: "uint256" }],
    outputs: [
      {
        name: "",
        type: "tuple",
        components: [
          { name: "txId", type: "uint256" },
          { name: "releaseTime", type: "uint256" },
          { name: "status", type: "uint8" },
          {
            name: "params",
            type: "tuple",
            components: [
              { name: "requester", type: "address" },
              { name: "target", type: "address" },
              { name: "value", type: "uint256" },
              { name: "gasLimit", type: "uint256" },
              { name: "operationType", type: "bytes32" },
              { name: "executionSelector", type: "bytes4" },
              { name: "executionParams", type: "bytes" }
            ]
          },
          { name: "message", type: "bytes32" },
          { name: "resultHash", type: "bytes32" },
          {
            name: "payment",
            type: "tuple",
            components: [
              { name: "recipient", type: "address" },
              { name: "nativeTokenAmount", type: "uint256" },
              { name: "erc20TokenAddress", type: "address" },
              { name: "erc20TokenAmount", type: "uint256" }
            ]
          }
        ]
      }
    ]
  },
  {
    type: "function",
    name: "getTransactionHistory",
    stateMutability: "view",
    inputs: [
      { name: "fromTxId", type: "uint256" },
      { name: "toTxId", type: "uint256" }
    ],
    outputs: [
      {
        name: "",
        type: "tuple[]",
        components: [
          { name: "txId", type: "uint256" },
          { name: "releaseTime", type: "uint256" },
          { name: "status", type: "uint8" },
          {
            name: "params",
            type: "tuple",
            components: [
              { name: "requester", type: "address" },
              { name: "target", type: "address" },
              { name: "value", type: "uint256" },
              { name: "gasLimit", type: "uint256" },
              { name: "operationType", type: "bytes32" },
              { name: "executionSelector", type: "bytes4" },
              { name: "executionParams", type: "bytes" }
            ]
          },
          { name: "message", type: "bytes32" },
          { name: "resultHash", type: "bytes32" },
          {
            name: "payment",
            type: "tuple",
            components: [
              { name: "recipient", type: "address" },
              { name: "nativeTokenAmount", type: "uint256" },
              { name: "erc20TokenAddress", type: "address" },
              { name: "erc20TokenAmount", type: "uint256" }
            ]
          }
        ]
      }
    ]
  },
  {
    type: "function",
    name: "createMetaTxParams",
    stateMutability: "view",
    inputs: [
      { name: "handlerContract", type: "address" },
      { name: "handlerSelector", type: "bytes4" },
      { name: "action", type: "uint8" },
      { name: "deadline", type: "uint256" },
      { name: "maxGasPrice", type: "uint256" },
      { name: "signer", type: "address" }
    ],
    outputs: [
      {
        name: "",
        type: "tuple",
        components: [
          { name: "chainId", type: "uint256" },
          { name: "nonce", type: "uint256" },
          { name: "handlerContract", type: "address" },
          { name: "handlerSelector", type: "bytes4" },
          { name: "action", type: "uint8" },
          { name: "deadline", type: "uint256" },
          { name: "maxGasPrice", type: "uint256" },
          { name: "signer", type: "address" }
        ]
      }
    ]
  },
  {
    type: "function",
    name: "generateUnsignedMetaTransactionForNew",
    stateMutability: "view",
    inputs: [
      { name: "requester", type: "address" },
      { name: "target", type: "address" },
      { name: "value", type: "uint256" },
      { name: "gasLimit", type: "uint256" },
      { name: "operationType", type: "bytes32" },
      { name: "executionSelector", type: "bytes4" },
      { name: "executionParams", type: "bytes" },
      {
        name: "metaTxParams",
        type: "tuple",
        components: [
          { name: "chainId", type: "uint256" },
          { name: "nonce", type: "uint256" },
          { name: "handlerContract", type: "address" },
          { name: "handlerSelector", type: "bytes4" },
          { name: "action", type: "uint8" },
          { name: "deadline", type: "uint256" },
          { name: "maxGasPrice", type: "uint256" },
          { name: "signer", type: "address" }
        ]
      }
    ],
    outputs: [
      {
        name: "",
        type: "tuple",
        components: [
          {
            name: "txRecord",
            type: "tuple",
            components: [
              { name: "txId", type: "uint256" },
              { name: "releaseTime", type: "uint256" },
              { name: "status", type: "uint8" },
              {
                name: "params",
                type: "tuple",
                components: [
                  { name: "requester", type: "address" },
                  { name: "target", type: "address" },
                  { name: "value", type: "uint256" },
                  { name: "gasLimit", type: "uint256" },
                  { name: "operationType", type: "bytes32" },
                  { name: "executionSelector", type: "bytes4" },
                  { name: "executionParams", type: "bytes" }
                ]
              },
              { name: "message", type: "bytes32" },
              { name: "resultHash", type: "bytes32" },
              {
                name: "payment",
                type: "tuple",
                components: [
                  { name: "recipient", type: "address" },
                  { name: "nativeTokenAmount", type: "uint256" },
                  { name: "erc20TokenAddress", type: "address" },
                  { name: "erc20TokenAmount", type: "uint256" }
                ]
              }
            ]
          },
          {
            name: "params",
            type: "tuple",
            components: [
              { name: "chainId", type: "uint256" },
              { name: "nonce", type: "uint256" },
              { name: "handlerContract", type: "address" },
              { name: "handlerSelector", type: "bytes4" },
              { name: "action", type: "uint8" },
              { name: "deadline", type: "uint256" },
              { name: "maxGasPrice", type: "uint256" },
              { name: "signer", type: "address" }
            ]
          },
          { name: "message", type: "bytes32" },
          { name: "signature", type: "bytes" },
          { name: "data", type: "bytes" }
        ]
      }
    ]
  },
  {
    type: "function",
    name: "requestAndApproveExecution",
    stateMutability: "nonpayable",
    inputs: [
      {
        name: "metaTx",
        type: "tuple",
        components: [
          {
            name: "txRecord",
            type: "tuple",
            components: [
              { name: "txId", type: "uint256" },
              { name: "releaseTime", type: "uint256" },
              { name: "status", type: "uint8" },
              {
                name: "params",
                type: "tuple",
                components: [
                  { name: "requester", type: "address" },
                  { name: "target", type: "address" },
                  { name: "value", type: "uint256" },
                  { name: "gasLimit", type: "uint256" },
                  { name: "operationType", type: "bytes32" },
                  { name: "executionSelector", type: "bytes4" },
                  { name: "executionParams", type: "bytes" }
                ]
              },
              { name: "message", type: "bytes32" },
              { name: "resultHash", type: "bytes32" },
              {
                name: "payment",
                type: "tuple",
                components: [
                  { name: "recipient", type: "address" },
                  { name: "nativeTokenAmount", type: "uint256" },
                  { name: "erc20TokenAddress", type: "address" },
                  { name: "erc20TokenAmount", type: "uint256" }
                ]
              }
            ]
          },
          {
            name: "params",
            type: "tuple",
            components: [
              { name: "chainId", type: "uint256" },
              { name: "nonce", type: "uint256" },
              { name: "handlerContract", type: "address" },
              { name: "handlerSelector", type: "bytes4" },
              { name: "action", type: "uint8" },
              { name: "deadline", type: "uint256" },
              { name: "maxGasPrice", type: "uint256" },
              { name: "signer", type: "address" }
            ]
          },
          { name: "message", type: "bytes32" },
          { name: "signature", type: "bytes" },
          { name: "data", type: "bytes" }
        ]
      }
    ],
    outputs: [{ name: "", type: "uint256" }]
  },
  {
    type: "function",
    name: "executeWithTimeLock",
    stateMutability: "nonpayable",
    inputs: [
      { name: "target", type: "address" },
      { name: "value", type: "uint256" },
      { name: "functionSelector", type: "bytes4" },
      { name: "params", type: "bytes" },
      { name: "gasLimit", type: "uint256" },
      { name: "operationType", type: "bytes32" }
    ],
    outputs: [{ name: "txId", type: "uint256" }]
  },
  {
    type: "function",
    name: "approveTimeLockExecution",
    stateMutability: "nonpayable",
    inputs: [{ name: "txId", type: "uint256" }],
    outputs: [{ name: "", type: "uint256" }]
  },
  {
    type: "function",
    name: "cancelTimeLockExecution",
    stateMutability: "nonpayable",
    inputs: [{ name: "txId", type: "uint256" }],
    outputs: [{ name: "", type: "uint256" }]
  },
  {
    type: "event",
    name: "TxExecutionResult",
    inputs: [
      { name: "txId", type: "uint256", indexed: true },
      { name: "result", type: "bytes", indexed: false }
    ]
  },
  {
    type: "event",
    name: "TransactionEvent",
    inputs: [
      { name: "txId", type: "uint256", indexed: true },
      { name: "functionSelector", type: "bytes4", indexed: true },
      { name: "status", type: "uint8", indexed: false },
      { name: "requester", type: "address", indexed: true },
      { name: "target", type: "address", indexed: false },
      { name: "operationType", type: "bytes32", indexed: false },
      { name: "resultHash", type: "bytes32", indexed: false }
    ]
  }
] as const;

export const policyGuardAbi = parseAbi([
  "function vaultPolicies(address vault) external view returns (bool configured, bool active, uint128 maxBidAmount, uint128 maxTotalPosition, uint256 maxBidPriceQ96, uint256 totalSpent)",
  "function permittedAuctions(address vault, address auction) external view returns (bool)",
  "function getVaultBidIds(address vault, address auction) external view returns (uint256[])",
  "function remainingBudget(address vault) external view returns (uint256)",
  "function checkBidPolicy(address vault, address auction, uint256 maxPriceQ96, uint128 amount, address owner) external view returns (bool allowed, string reason)",
  "error PolicyNotActive(address vault)",
  "error AuctionNotPermitted(address vault, address auction)",
  "error InvalidBidRecipient(address providedOwner, address requiredVault)",
  "error InvalidBidValue(uint256 msgValue, uint128 amount)",
  "error PolicyBidAmountExceeded(uint128 requested, uint128 maxAllowed)",
  "error PolicyPositionLimitExceeded(uint256 projectedTotal, uint128 maxTotalPosition)",
  "error PolicyMaxBidPriceExceeded(uint256 requestedPriceQ96, uint256 maxBidPriceQ96)"
]);

export const ccaLensAbi = [
  {
    type: "function",
    name: "state",
    stateMutability: "nonpayable",
    inputs: [{ name: "auction", type: "address" }],
    outputs: [
      {
        name: "",
        type: "tuple",
        components: [
          {
            name: "checkpoint",
            type: "tuple",
            components: [
              { name: "clearingPrice", type: "uint256" },
              { name: "currencyRaisedAtClearingPriceQ96X7", type: "uint256" },
              { name: "cumulativeMpsPerPrice", type: "uint256" },
              { name: "cumulativeMps", type: "uint24" },
              { name: "prev", type: "uint64" },
              { name: "next", type: "uint64" }
            ]
          },
          { name: "currencyRaised", type: "uint256" },
          { name: "totalCleared", type: "uint256" },
          { name: "isGraduated", type: "bool" }
        ]
      }
    ]
  }
] as const;

export const ccaAbi = parseAbi([
  "function clearingPrice() external view returns (uint256)",
  "function isGraduated() external view returns (bool)",
  "function currencyRaised() external view returns (uint256)",
  "function totalCleared() external view returns (uint256)",
  "function startBlock() external view returns (uint64)",
  "function endBlock() external view returns (uint64)",
  "function claimBlock() external view returns (uint64)",
  "function floorPrice() external view returns (uint256)",
  "function tickSpacing() external view returns (uint256)",
  "function submitBid(uint256 maxPriceQ96, uint128 amount, address owner, uint256 prevTickPriceQ96, bytes hookData) external payable returns (uint256)",
  "function exitBid(uint256 bidId) external",
  "function claimTokensBatch(address owner, uint256[] bidIds) external"
]);

export const permissionedResolverAbi = parseAbi([
  "function text(bytes32 node, string key) external view returns (string)",
  "function setText(bytes32 node, string key, string value) external",
  "function data(bytes32 node, string key) external view returns (bytes)",
  "function addr(bytes32 node) external view returns (address)",
  "function setAddr(bytes32 node, address a) external",
  "function setAddr(bytes32 node, uint256 coinType, bytes a) external",
  "function hasRoles(uint256 resource, uint256 roleBitmap, address account) external view returns (bool)",
  "error EACUnauthorizedAccountRoles(uint256 resource, uint256 roleBitmap, address account)"
]);

export const identityRegistryAbi = parseAbi([
  "function ownerOf(uint256 tokenId) external view returns (address)",
  "function tokenURI(uint256 tokenId) external view returns (string)",
  "function getMetadata(uint256 agentId, string metadataKey) external view returns (bytes)",
  "function getAgentWallet(uint256 agentId) external view returns (address)"
]);

export const erc20Abi = parseAbi([
  "function balanceOf(address owner) external view returns (uint256)",
  "function allowance(address owner, address spender) external view returns (uint256)",
  "function symbol() external view returns (string)",
  "function decimals() external view returns (uint8)"
]);

export const liquidityAdapterAbi = parseAbi([
  "function positionCount() external view returns (uint256)",
  "function positions(uint256 index) external view returns (uint256 positionId, address vault, address auction, address token, uint256 tokenAmount, uint256 currencyAmount, uint160 sqrtPriceX96, int24 tickLower, int24 tickUpper, uint256 timestamp)"
]);
