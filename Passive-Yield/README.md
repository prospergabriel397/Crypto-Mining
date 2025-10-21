# Liquidity Mining Rewards Contract

## Overview

This smart contract implements a liquidity mining program on the Stacks blockchain. Users can stake LP (Liquidity Provider) tokens to earn reward tokens over time. The reward distribution is proportional to the amount staked and the duration of staking.

## Features

- Stake LP tokens to earn rewards
- Proportional reward distribution based on staking amount and time
- Configurable reward rates
- Emergency withdrawal mechanism
- Cooldown period for normal withdrawals
- Minimum stake requirements
- Emergency shutdown capability
- Owner-controlled reward pool funding

## Contract Initialization

The contract must be initialized before use by calling the `initialize` function with two SIP-010 compliant token contracts:

```clarity
(initialize <reward-token> <staking-token>)
```

- `reward-token`: The token distributed as rewards
- `staking-token`: The LP token users stake

Only the initializer becomes the contract owner with administrative privileges.

## User Functions

### Deposit Tokens

Stake LP tokens to start earning rewards:

```clarity
(deposit-tokens <amount> <staking-token>)
```

Requirements:
- Amount must be positive
- Must meet minimum stake requirement for new stakers
- Emergency shutdown must not be active
- Must use the correct staking token

### Withdraw Tokens

Remove staked tokens after the cooldown period:

```clarity
(withdraw-tokens <amount> <staking-token>)
```

Requirements:
- Sufficient staked balance
- Cooldown period (144 blocks) must have passed since last stake
- Must use the correct staking token

### Harvest Rewards

Claim accumulated rewards without withdrawing staked tokens:

```clarity
(harvest-rewards <reward-token>)
```

Requirements:
- Must have an active staking position
- Sufficient rewards in the pool
- Must use the correct reward token

### Emergency Withdraw

Immediately withdraw all staked tokens, forfeiting all rewards:

```clarity
(emergency-withdraw-all <staking-token>)
```

This bypasses the cooldown period but results in loss of all unclaimed rewards.

## Owner Functions

### Fund Reward Pool

Add reward tokens to the contract pool:

```clarity
(fund-reward-pool <amount> <reward-token>)
```

### Configure Reward Rate

Adjust the reward distribution rate:

```clarity
(configure-reward-rate <new-rate>)
```

Valid range: 1 to 1000 rewards per block

### Toggle Emergency Shutdown

Enable or disable emergency shutdown mode:

```clarity
(toggle-emergency-shutdown)
```

When active, prevents new deposits while allowing withdrawals.

### Set Minimum Stake Amount

Update the minimum required stake for new depositors:

```clarity
(set-minimum-stake-amount <new-minimum>)
```

## Read-Only Functions

### Get Current Reward Rate

```clarity
(get-current-reward-rate)
```

Returns the current rewards distributed per block.

### Get Total Staked

```clarity
(get-total-staked)
```

Returns the total amount of tokens staked in the pool.

### Get User Position

```clarity
(get-user-position <user-address>)
```

Returns detailed information about a user's staking position:
- staked-balance
- reward-checkpoint
- last-stake-block
- total-rewards-claimed

### Get Pending Rewards

```clarity
(get-pending-rewards <user-address>)
```

Calculates pending rewards for a user without claiming them.

### Get Emergency Shutdown Status

```clarity
(get-emergency-shutdown-status)
```

Returns whether emergency shutdown is currently active.

### Get Minimum Stake Amount

```clarity
(get-minimum-stake-amount)
```

Returns the current minimum stake requirement.

### Get Reward Pool Balance

```clarity
(get-reward-pool-balance)
```

Returns the current balance of the reward pool.

### Get Emergency Withdrawal Info

```clarity
(get-emergency-withdrawal-info <user-address>)
```

Returns information about a user's emergency withdrawal if applicable.

### Get Contract Stats

```clarity
(get-contract-stats)
```

Returns comprehensive contract statistics including total staked, reward rate, accumulated rewards, pool balance, shutdown status, and minimum stake.

## Error Codes

- `u100`: Unauthorized access
- `u101`: Contract not initialized
- `u102`: Contract already initialized
- `u103`: Insufficient staked balance
- `u104`: Invalid amount provided
- `u105`: Invalid reward rate
- `u106`: Invalid reward token
- `u107`: Invalid staking token
- `u109`: Reward update failed
- `u110`: Token transfer failed
- `u111`: Arithmetic overflow detected
- `u112`: Arithmetic underflow detected
- `u113`: Emergency shutdown active
- `u114`: Below minimum stake
- `u115`: Cooldown period active
- `u116`: Insufficient reward pool

## Constants

- **Calculation Precision**: 1,000,000 (used for fixed-point arithmetic)
- **Minimum Reward Rate**: 1 per block
- **Maximum Reward Rate**: 1,000 per block
- **Cooldown Period**: 144 blocks (approximately 24 hours)
- **Default Minimum Stake**: 1,000 tokens

## Security Features

1. **Owner Authorization**: Critical functions restricted to contract owner
2. **Emergency Shutdown**: Allows owner to pause deposits in crisis situations
3. **Cooldown Period**: Prevents rapid stake/unstake manipulation
4. **Minimum Stake**: Prevents dust attacks
5. **Overflow Protection**: Checks for arithmetic overflow in calculations
6. **Token Validation**: Ensures only correct tokens are used

## Reward Calculation Mechanism

Rewards are calculated using a checkpoint system:

1. Global accumulated rewards per token are updated each block
2. User rewards = (staked balance × global accumulated rewards) - user checkpoint
3. When users stake/unstake, their checkpoint is updated
4. Rewards are distributed proportionally to stake size and duration