---
name: akita-wallet-sdk
description: Use the Akita `WalletSDK` from `@akita-protocol/sdk/wallet` to create ARC-58 abstracted account wallets, install and invoke plugins, manage escrows, configure allowances (flat / window / drip), estimate costs, and pre-authorize transaction batches via execution keys. Use when writing TypeScript against the Akita wallet SDK, integrating a React or Node client, building a new dApp, or scripting plugin interactions. Strong triggers include "newWallet", "WalletFactorySDK", "addPlugin", "usePlugin", "addAllowances", "reclaimFunds", "build.usePlugin", "fundsRequest", "executionKey", "isFlatAllowance".
---

# Akita Wallet SDK

High-level client for ARC-58 abstracted account wallets. Use this skill when writing TypeScript that creates wallets, installs plugins, spends through escrows, or estimates costs before sending.

## Package and imports

```typescript
// Core wallet surface
import {
  WalletSDK,
  WalletFactorySDK,
  newWallet,
  CallerType,
  // Allowance type guards
  isFlatAllowance,
  isWindowAllowance,
  isDripAllowance,
} from '@akita-protocol/sdk/wallet'

// Plugin SDKs live in the same sub-path
import {
  PayPluginSDK,
  OptInPluginSDK,
  AsaMintPluginSDK,
  DAOPluginSDK,
  SocialPluginSDK,
  StakingPluginSDK,
  StakingPoolPluginSDK,
  MarketplacePluginSDK,
  AuctionPluginSDK,
  RafflePluginSDK,
  PollPluginSDK,
  RewardsPluginSDK,
  SubscriptionsPluginSDK,
  HyperSwapPluginSDK,
  GatePluginSDK,
  NFDPluginSDK,
  UpdateAkitaDAOPluginSDK,
} from '@akita-protocol/sdk/wallet'

// Every non-wallet SDK follows the same construction pattern; network helpers:
import { getNetworkAppIds, setCurrentNetwork } from '@akita-protocol/sdk'
```

## Create a wallet

Prefer `newWallet` — it creates the app and calls `register({ escrow: '' })` in one step.

```typescript
import { AlgorandClient } from '@algorandfoundation/algokit-utils'
import { newWallet } from '@akita-protocol/sdk/wallet'

const algorand = AlgorandClient.fromEnvironment()

const wallet = await newWallet({
  algorand,
  factoryParams: {
    appId: WALLET_FACTORY_APP_ID,   // from env or getNetworkAppIds()
    defaultSender: sender,
    defaultSigner: signer,
  },
  sender,
  signer,
  nickname: 'my_wallet',
  admin: customAdmin,                 // optional, defaults to sender
  referrer: referrerAddress,          // optional
})
```

Factory-then-register path (use when you need the raw result between create and register):

```typescript
const factory = new WalletFactorySDK({
  factoryParams: { appId: WALLET_FACTORY_APP_ID },
  algorand,
})
const wallet = await factory.new({ sender, signer, nickname: 'my_wallet' })
await wallet.register({ escrow: '' })
```

Load an existing wallet:

```typescript
const existing = await factory.get({ appId: walletAppId })
```

## Fund the wallet (MBR)

Every time you add a plugin / escrow / allowance, the wallet app needs more MBR. Compute it first, then fund.

```typescript
const mbr = await wallet.getMbr({
  escrow: '',
  methodCount: 0n,
  plugin: '',
  groups: 0n,
})

await wallet.client.appClient.fundAppAccount({
  amount: algokit.microAlgo(mbr.plugins),
})
```

## Install plugins

`addPlugin` is the single entry point for everything installable. Key option combinations:

```typescript
// Global: anyone can call through the wallet
await wallet.addPlugin({ client: payPlugin, callerType: CallerType.Global })

// Caller-specific, with a cooldown per method
await wallet.addPlugin({
  client: payPlugin,
  caller: userAddress,
  useRounds: true,
  methods: [{ name: payPlugin.pay(), cooldown: 100n }],
})

// Named plugin for easier reference
await wallet.addPlugin({
  client: stakingPlugin,
  callerType: CallerType.Global,
  name: 'staking',
})

// Remove
await wallet.removePlugin({
  plugin: payPlugin.appId,
  caller: ALGORAND_ZERO_ADDRESS_STRING,
  escrow: '',
})
```

Full option set:

| Option | Type | Meaning |
|---|---|---|
| `client` | SDK instance | Plugin SDK to install |
| `callerType` | `CallerType` | `Global`: anyone can invoke. `Admin`: the wallet's admin. `Other` (the default): the `caller` you pass |
| `caller` | `string` | The one address that may invoke (not with `Global` or `Admin`: the types refuse both together) |
| `name` | `string` | Named plugin alias |
| `methods` | `{ name, cooldown }[]` | Method-level cooldowns |
| `escrow` | `string` | Bind plugin to a named escrow |
| `allowances` | `Allowance[]` | Spending allowances (requires escrow) |
| `useRounds` | `boolean` | Cooldowns in rounds vs timestamps |
| `useExecutionKey` | `boolean` | Require pre-authorized execution keys |
| `coverFees` | `boolean` | Wallet pays txn fees |
| `cooldown` | `bigint` | Plugin-wide cooldown |
| `lastValid` | `bigint` | Expiration round |
| `admin` | `boolean` | Grant admin privileges |

## Invoke plugins

Every plugin call goes through `wallet.usePlugin({...})` with one or more `calls` composed from the plugin SDK.

```typescript
await wallet.usePlugin({
  callerType: CallerType.Global,
  consolidateFees: true,
  calls: [
    payPlugin.pay({
      payments: [{ receiver, asset: 0n, amount: 1_000_000n }],
    }),
  ],
})
```

Batching multiple calls in one group:

```typescript
await wallet.usePlugin({
  callerType: CallerType.Global,
  consolidateFees: true,
  calls: [
    optInPlugin.optIn({ assets: [assetId] }),
    payPlugin.pay({
      payments: [{ receiver, asset: assetId, amount: 100_000_000n }],
    }),
  ],
})
```

## Pay limits (receiver and asset policies)

A Pay grant can be limited to a set of receivers and assets. The policy lives in Meta (written through the MetaPlugin in the admin window). A grant anyone may call (`callerType: CallerType.Global`) needs a policy unless it uses execution keys. It takes one of two forms, and `encodePayPolicy` picks:

- **A list**, held in the policy itself, while it fits (`PAY_LIST_POLICY_MAX_BYTES`, 1016 bytes: about 30 receivers). Plain `pay` is checked against it. Nothing to publish, no proofs.
- **Merkle roots** of a receivers tree and an assets tree, for longer lists (any size). The full lists are published to IPFS and the policy ends with their URI; each payment carries a proof (`payWithProofs`).

```typescript
import { encodePayPolicy, payPolicyNeedsTrees, payLimitsDocument } from '@akita-protocol/sdk/wallet'

const limits = { recipients: [alice, bob /* ... */], assets: [0n, usdc] }
// Only long lists need publishing: pin payLimitsDocument(limits) as pay-limits.json first
const uri = payPolicyNeedsTrees(limits) ? `ipfs://${cid}/pay-limits.json` : undefined
const body = encodePayPolicy(limits, 'merkle', uri)
// As the wallet's admin, through the MetaPlugin's admin grant (expectedRevision from payPlugin.readPolicy)
await wallet.usePlugin({ calls: [metaPlugin.configurePolicy({ plugin: payPlugin.appId, caller, escrow, expectedRevision, body })] })
```

Paying through a limited grant: resolve the trees first and pass them as `limits` when there are any (the call becomes `payWithProofs`):

```typescript
const limits = await payPlugin.resolveLimits({ wallet: wallet.appId, caller: agentAddress, escrow: 'budget' })
await wallet.usePlugin({
  escrow: 'budget',
  calls: [payPlugin.pay({ payments: [{ receiver, asset: 0n, amount: 1_000_000n }], ...(limits ? { limits } : {}) })],
})
```

- `resolveLimits` returns `undefined` when the grant has no policy or a list policy, so the same code works for every grant. For merkle roots it fetches the list (ipfs:// through the Akita and Pinata gateways) and checks it rebuilds the roots; cache the result per policy revision (`readPolicy`).
- A receiver or asset outside a merkle policy throws before anything is sent; outside a list policy, Pay refuses the payment. A policy written before the grant was last reinstalled is stale and refuses payments until it is rewritten.
- Installing Pay with `methods`: `payPlugin.pay()` (no arguments) returns both the `pay` and `payWithProofs` selectors, so allow both.
- Pay deployments created before merkle policies (no `policy_format` global, `readPayPolicyFormat` says `list`) read only lists, of at most 8 receivers and 8 assets: pass `'list'` as the format.

## Escrows

Escrows are named spending pools inside the wallet. Most useful with allowances.

```typescript
// Create by adding a plugin with an escrow name
await wallet.addPlugin({ client: payPlugin, callerType: CallerType.Global, escrow: 'budget' })

// Or create explicitly
await wallet.newEscrow({ escrow: 'savings' })

// Query
const all = await wallet.getEscrows()
const one = await wallet.getEscrow('budget')

// Lock/unlock, opt-in, reclaim
await wallet.toggleEscrowLock({ escrow: 'savings' })
await wallet.optInEscrow({ escrow: 'savings', assets: [assetId] })
await wallet.reclaimFunds({
  escrow: 'savings',
  reclaims: [[0n, 1_000_000n, false]],  // [asset, amount, closeOut]
})
```

## Allowances (flat, window, drip)

Three allowance shapes live under a `{ escrow, asset }` key. The type discriminator is `type: 'flat' | 'window' | 'drip'`.

```typescript
// Flat: one-time budget
await wallet.addPlugin({
  client: payPlugin,
  callerType: CallerType.Global,
  escrow: 'budget',
  allowances: [{ type: 'flat', asset: 0n, amount: 10_000_000n }],
})

// Window: amount per interval
await wallet.addPlugin({
  client: payPlugin,
  callerType: CallerType.Global,
  escrow: 'monthly',
  allowances: [{
    type: 'window',
    asset: 0n,
    amount: 10_000_000n,
    interval: 100n,
    useRounds: true,
  }],
})

// Drip: rate-based accrual capped at max
await wallet.addPlugin({
  client: payPlugin,
  callerType: CallerType.Global,
  escrow: 'salary',
  allowances: [{
    type: 'drip',
    asset: 0n,
    rate: 1_000_000n,
    interval: 10n,
    max: 10_000_000n,
    useRounds: true,
  }],
})
```

Spend against an allowance with `fundsRequest`:

```typescript
await wallet.usePlugin({
  escrow: 'budget',
  callerType: CallerType.Global,
  calls: [payPlugin.pay({ payments: [{ receiver, amount: 5_000_000n, asset: 0n }] })],
  fundsRequest: [{ amount: 5_000_000n, asset: 0n }],
})
```

Inspect an on-chain allowance and narrow by type:

```typescript
const info = await wallet.getAllowance(key)

if (isFlatAllowance(info)) {
  // info.amount, info.spent
} else if (isWindowAllowance(info)) {
  // info.amount, info.spent, info.interval
} else if (isDripAllowance(info)) {
  // info.rate, info.max, info.lastLeftover, info.interval
}
```

## Cost estimation with `build.usePlugin`

Preview the expected cost before sending. `build.usePlugin` simulates once and returns `expectedCost` with a `send()` you can still call. There is no `wallet.prepare`.

```typescript
const prepared = await wallet.build.usePlugin({
  callerType: CallerType.Global,
  calls: [payPlugin.pay({ payments: [{ receiver, amount: 1_000_000n, asset: 0n }] })],
})

console.log(prepared.expectedCost.networkFees)
console.log(prepared.expectedCost.totalAlgo)
console.log(prepared.expectedCost.subtotals)

const result = await prepared.send()
```

`expectedCost` shape:

```typescript
type ExpectedCost = {
  payments: AssetPayment[]                        // per-asset breakdown
  networkFees: bigint                             // sum of txn fees
  subtotals: { asset: bigint; amount: bigint }[]
  totalAlgo: bigint                               // total ALGO cost
  accountDeltas?: AccountDelta[]
}

type AssetPayment = {
  asset: bigint
  amount: bigint   // actual payment
  mbr: bigint      // MBR locked
  fee: bigint      // non-refundable fee
  total: bigint    // amount + mbr + fee
}
```

## Deferred execution via execution keys

Use `build.usePlugin` to compile a group of transactions, stash an execution key, and let a third party submit later.

```typescript
const execution = await wallet.build.usePlugin({
  sender: executorAddress,           // who will submit
  signer: executorSigner,
  lease: 'my_lease',
  windowSize: 2000n,                 // validity window (rounds)
  callerType: CallerType.Global,
  calls: [payPlugin.pay({ payments: [{ receiver, amount: 1_000_000n, asset: 0n }] })],
})

// Wallet owner registers the pre-authorized execution key
await wallet.addExecutionKey({
  lease: execution.lease,
  groups: execution.ids,
  firstValid: execution.firstValid,
  lastValid: execution.lastValid,
})

// Later, a third party signs and submits one of the windows
// import { sendPrepared } from '@akita-protocol/sdk'
await sendPrepared(execution.windows[0], algorand.client.algod)
```

This pattern is exactly what `scripts/script-base.ts` uses for DAO-approved contract upgrades (`runUpdate`).

## Profile and admin

```typescript
await wallet.setNickname({ nickname: 'alice' })
await wallet.setAvatar({ avatar: avatarAssetId })
await wallet.setBanner({ banner: bannerAssetId })
await wallet.setBio({ bio: 'Hello world' })

await wallet.changeAdmin({ newAdmin: newAdminAddress })
await wallet.verifyAuthAddress()

```

## SDK construction pattern (shared by every Akita SDK)

Every SDK in `@akita-protocol/sdk/*` follows the same shape. The `appId` resolves in the order: explicit param > env var > network config.

```typescript
const sdk = new SomeSDK({
  algorand,
  factoryParams: {
    appId: APP_ID,
    defaultSender: sender,
    defaultSigner: signer,
  },
  readerAccount: readOnlyAddress,   // optional; for read-only queries
})
```

Network resolution:

```typescript
import { setCurrentNetwork, getCurrentNetwork, getNetworkAppIds } from '@akita-protocol/sdk'

setCurrentNetwork('mainnet')
const appIds = getNetworkAppIds()  // { dao, wallet, walletFactory, ... }
```

Environment variables recognized by the SDK:

```
ALGORAND_NETWORK=mainnet
WALLET_FACTORY_APP_ID=...
PAY_PLUGIN_APP_ID=...
DAO_APP_ID=...
# ...one per contract
```

## End-to-end example

Create a wallet, install Pay, estimate cost, send, verify the spend.

```typescript
import { AlgorandClient, microAlgo } from '@algorandfoundation/algokit-utils'
import { newWallet, PayPluginSDK } from '@akita-protocol/sdk/wallet'

const algorand = AlgorandClient.fromEnvironment()

const wallet = await newWallet({
  algorand,
  factoryParams: { appId: WALLET_FACTORY_APP_ID, defaultSender: sender, defaultSigner: signer },
  sender,
  signer,
  nickname: 'main',
})

const payPlugin = new PayPluginSDK({
  algorand,
  factoryParams: { appId: PAY_PLUGIN_APP_ID },
})

// Fund and install
const mbr = await wallet.getMbr({ escrow: '', methodCount: 0n, plugin: '', groups: 0n })
await wallet.client.appClient.fundAppAccount({ amount: microAlgo(mbr.plugins) })
await wallet.addPlugin({ client: payPlugin, callerType: CallerType.Global })

// Preview
const prepared = await wallet.build.usePlugin({
  callerType: CallerType.Global,
  calls: [payPlugin.pay({ payments: [{ receiver, asset: 0n, amount: 1_000_000n }] })],
})
console.log('Expected ALGO cost:', prepared.expectedCost.totalAlgo)

// Send
await prepared.send()
```

## Common mistakes to avoid

- **Forgetting to fund MBR** before `addPlugin` / `newEscrow` — the call will fail with a min-balance error.
- **Passing `caller` with `callerType: CallerType.Global`** — the types refuse both together; pick one model per plugin install.
- **Spending through an allowance without `fundsRequest`** — allowances only gate `fundsRequest` amounts; plain plugin calls bypass them and will hit the global spend check instead.
- **Reusing the same `lease` for `build.usePlugin`** — every execution key is keyed by `lease`; collisions overwrite. Append a timestamp (`Date.now() % 1_000_000`) as the pattern in `script-base.ts` does.
- **Assuming `getNetworkAppIds()` resolves without `setCurrentNetwork` or `ALGORAND_NETWORK`** — it returns localnet by default.
- **Passing plugin instances instead of `client.appId` to `removePlugin`** — `removePlugin` takes a raw app ID, not an SDK instance.

## Reference

- `WalletSDK` methods: `register`, `verifyAuthAddress`, `changeAdmin`, `getMbr`, `getGlobalState`, `getAdmin`
- Plugins: `addPlugin`, `usePlugin`, `removePlugin`, `getPlugins`, `getPluginByKey`, `getNamedPlugins`, `getPluginByName`, `canCall`
- Escrows: `newEscrow`, `getEscrows`, `getEscrow`, `toggleEscrowLock`, `optInEscrow`, `reclaimFunds`, `getEscrowTeardown`, `deleteEscrow`
- Allowances: `addAllowances`, `removeAllowances`, `getAllowances`, `getAllowance`
- Profile: `setNickname`, `setAvatar`, `setBanner`, `setBio`
- Execution keys: `addExecutionKey`, `removeExecutionKey`, `getExecutions`, `getExecution`
- Advanced: `build.usePlugin`, `group()`
