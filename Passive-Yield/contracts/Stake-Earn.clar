;; Liquidity Mining Rewards Contract
;; This contract manages a liquidity mining program where users stake LP tokens
;; to earn reward tokens over time. The reward distribution is proportional to
;; the amount staked and the duration of staking.

;; SIP-010 fungible token trait for token interactions
(use-trait fungible-token-trait .sip-010-trait.sip-010-trait)

;; Contract state variables
(define-data-var reward-token-contract (optional principal) none)
(define-data-var staking-token-contract (optional principal) none)
(define-data-var rewards-per-block uint u100)
(define-data-var last-reward-update-block uint u0)
(define-data-var accumulated-rewards-per-token uint u0)
(define-data-var total-staked-amount uint u0)
(define-data-var contract-owner (optional principal) none)
(define-data-var emergency-shutdown-active bool false)
(define-data-var minimum-stake-amount uint u1000)
(define-data-var reward-pool-balance uint u0)

;; Numeric constants for calculations and validation
(define-constant calculation-precision u1000000)
(define-constant minimum-reward-rate u1)
(define-constant maximum-reward-rate u1000)
(define-constant cooldown-period-blocks u144)

;; Error codes for contract operations
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-CONTRACT-NOT-INITIALIZED (err u101))
(define-constant ERR-CONTRACT-ALREADY-INITIALIZED (err u102))
(define-constant ERR-INSUFFICIENT-STAKED-BALANCE (err u103))
(define-constant ERR-INVALID-AMOUNT-PROVIDED (err u104))
(define-constant ERR-INVALID-REWARD-RATE (err u105))
(define-constant ERR-INVALID-REWARD-TOKEN (err u106))
(define-constant ERR-INVALID-STAKING-TOKEN (err u107))
(define-constant ERR-REWARD-UPDATE-FAILED (err u109))
(define-constant ERR-TOKEN-TRANSFER-FAILED (err u110))
(define-constant ERR-ARITHMETIC-OVERFLOW-DETECTED (err u111))
(define-constant ERR-ARITHMETIC-UNDERFLOW-DETECTED (err u112))
(define-constant ERR-EMERGENCY-SHUTDOWN-ACTIVE (err u113))
(define-constant ERR-BELOW-MINIMUM-STAKE (err u114))
(define-constant ERR-COOLDOWN-PERIOD-ACTIVE (err u115))
(define-constant ERR-INSUFFICIENT-REWARD-POOL (err u116))

;; Maps staker addresses to their staking positions and reward calculations
(define-map staker-positions 
  {user-address: principal}
  {staked-balance: uint, reward-checkpoint: uint, last-stake-block: uint, total-rewards-claimed: uint}
)

;; Tracks emergency withdrawal timestamps for users
(define-map emergency-withdrawals
  {user-address: principal}
  {withdrawal-block: uint, amount-withdrawn: uint}
)

;; Initializes the liquidity mining contract with reward and staking tokens
(define-public (initialize (reward-token <fungible-token-trait>) (staking-token <fungible-token-trait>))
  (let 
    (
      (caller-address tx-sender)
      (reward-token-address (contract-of reward-token))
      (staking-token-address (contract-of staking-token))
    )
    ;; Ensure contract hasn't been initialized previously
    (asserts! (is-none (var-get contract-owner)) ERR-CONTRACT-ALREADY-INITIALIZED)
    
    ;; Validate reward token implements required SIP-010 functions
    (asserts! (is-ok (contract-call? reward-token get-name)) ERR-INVALID-REWARD-TOKEN)
    (asserts! (is-ok (contract-call? reward-token get-symbol)) ERR-INVALID-REWARD-TOKEN)
    (asserts! (is-ok (contract-call? reward-token get-decimals)) ERR-INVALID-REWARD-TOKEN)
    
    ;; Validate staking token implements required SIP-010 functions
    (asserts! (is-ok (contract-call? staking-token get-name)) ERR-INVALID-STAKING-TOKEN)
    (asserts! (is-ok (contract-call? staking-token get-symbol)) ERR-INVALID-STAKING-TOKEN)
    (asserts! (is-ok (contract-call? staking-token get-decimals)) ERR-INVALID-STAKING-TOKEN)
    
    ;; Configure contract state with validated tokens
    (var-set reward-token-contract (some reward-token-address))
    (var-set staking-token-contract (some staking-token-address))
    (var-set last-reward-update-block block-height)
    (var-set contract-owner (some caller-address))
    (ok true)
  )
)

;; Verifies if the transaction sender is the contract owner
(define-private (verify-owner-access)
  (match (var-get contract-owner)
    authorized-owner (is-eq tx-sender authorized-owner)
    false
  )
)

;; Recalculates reward accumulation based on elapsed time
(define-private (recalculate-rewards)
  (let (
    (current-block-height block-height)
    (blocks-elapsed (- current-block-height (var-get last-reward-update-block)))
    (rewards-generated (/ (* blocks-elapsed (var-get rewards-per-block)) calculation-precision))
    (total-staking-pool (var-get total-staked-amount))
  )
    ;; Only update rewards if there are active stakers
    (if (> total-staking-pool u0)
      (let ((updated-rewards-per-token (+ (var-get accumulated-rewards-per-token) 
                                           (/ (* rewards-generated calculation-precision) total-staking-pool))))
        ;; Check for overflow in reward calculation
        (if (< updated-rewards-per-token (var-get accumulated-rewards-per-token))
          ERR-ARITHMETIC-OVERFLOW-DETECTED
          (begin
            (var-set accumulated-rewards-per-token updated-rewards-per-token)
            (var-set last-reward-update-block current-block-height)
            (ok true))))
      (begin
        ;; Update timestamp even when no stakers present
        (var-set last-reward-update-block current-block-height)
        (ok true))
    )
  )
)

;; Calculates the pending rewards for a specific user without claiming
(define-private (calculate-pending-rewards (user-address principal))
  (let (
    (user-position (default-to {staked-balance: u0, reward-checkpoint: u0, last-stake-block: u0, total-rewards-claimed: u0}
                                (map-get? staker-positions {user-address: user-address})))
    (user-staked-balance (get staked-balance user-position))
    (user-reward-checkpoint (get reward-checkpoint user-position))
  )
    (if (is-eq user-staked-balance u0)
      u0
      (let (
        (raw-reward-calculation (- (* user-staked-balance (var-get accumulated-rewards-per-token)) 
                                   (* user-reward-checkpoint calculation-precision)))
      )
        (/ raw-reward-calculation calculation-precision)
      )
    )
  )
)

;; Allows users to deposit LP tokens into the staking pool
(define-public (deposit-tokens (deposit-amount uint) (staking-token <fungible-token-trait>))
  (let (
    (user-address tx-sender)
    (user-position (default-to {staked-balance: u0, reward-checkpoint: u0, last-stake-block: u0, total-rewards-claimed: u0} 
                                (map-get? staker-positions {user-address: user-address})))
    (existing-balance (get staked-balance user-position))
    (total-claimed (get total-rewards-claimed user-position))
  )
    ;; Ensure emergency shutdown is not active
    (asserts! (not (var-get emergency-shutdown-active)) ERR-EMERGENCY-SHUTDOWN-ACTIVE)
    
    ;; Validate deposit amount is positive
    (asserts! (> deposit-amount u0) ERR-INVALID-AMOUNT-PROVIDED)
    
    ;; Check if deposit meets minimum stake requirement for new stakers
    (asserts! (or (> existing-balance u0) (>= deposit-amount (var-get minimum-stake-amount))) 
              ERR-BELOW-MINIMUM-STAKE)
    
    ;; Verify correct staking token is being used
    (asserts! (is-eq (contract-of staking-token) 
                     (unwrap! (var-get staking-token-contract) ERR-CONTRACT-NOT-INITIALIZED)) 
              ERR-INVALID-STAKING-TOKEN)
    
    ;; Update rewards before modifying staking position
    (match (recalculate-rewards)
      reward-update-success
        (begin
          ;; Record updated staking position
          (map-set staker-positions 
            {user-address: user-address}
            {
              staked-balance: (+ existing-balance deposit-amount),
              reward-checkpoint: (/ (* (+ existing-balance deposit-amount) 
                                      (var-get accumulated-rewards-per-token)) 
                                   calculation-precision),
              last-stake-block: block-height,
              total-rewards-claimed: total-claimed
            }
          )
          ;; Increment total staked amount in pool
          (var-set total-staked-amount (+ (var-get total-staked-amount) deposit-amount))
          
          ;; Transfer tokens from user to contract
          (as-contract (contract-call? staking-token transfer deposit-amount user-address 
                                      (as-contract tx-sender) none))
        )
      update-error (err update-error)
    )
  )
)

;; Allows users to remove their staked LP tokens with cooldown check
(define-public (withdraw-tokens (withdrawal-amount uint) (staking-token <fungible-token-trait>))
  (let (
    (user-address tx-sender)
    (user-position (unwrap! (map-get? staker-positions {user-address: user-address}) 
                            ERR-INSUFFICIENT-STAKED-BALANCE))
    (existing-balance (get staked-balance user-position))
    (last-stake (get last-stake-block user-position))
    (total-claimed (get total-rewards-claimed user-position))
  )
    ;; Ensure user has sufficient staked balance
    (asserts! (>= existing-balance withdrawal-amount) ERR-INSUFFICIENT-STAKED-BALANCE)
    
    ;; Check cooldown period has passed since last stake
    (asserts! (>= (- block-height last-stake) cooldown-period-blocks) ERR-COOLDOWN-PERIOD-ACTIVE)
    
    ;; Verify correct staking token is being used
    (asserts! (is-eq (contract-of staking-token) 
                     (unwrap! (var-get staking-token-contract) ERR-CONTRACT-NOT-INITIALIZED)) 
              ERR-INVALID-STAKING-TOKEN)
    
    ;; Update rewards before modifying staking position
    (match (recalculate-rewards)
      reward-update-success
        (begin
          ;; Record updated staking position
          (map-set staker-positions 
            {user-address: user-address}
            {
              staked-balance: (- existing-balance withdrawal-amount),
              reward-checkpoint: (/ (* (- existing-balance withdrawal-amount) 
                                      (var-get accumulated-rewards-per-token)) 
                                   calculation-precision),
              last-stake-block: last-stake,
              total-rewards-claimed: total-claimed
            }
          )
          ;; Decrease total staked amount in pool
          (var-set total-staked-amount (- (var-get total-staked-amount) withdrawal-amount))
          
          ;; Transfer tokens from contract back to user
          (as-contract (contract-call? staking-token transfer withdrawal-amount tx-sender 
                                      user-address none))
        )
      update-error (err update-error)
    )
  )
)

;; Distributes accumulated rewards to the user
(define-public (harvest-rewards (reward-token <fungible-token-trait>))
  (let (
    (user-address tx-sender)
    (user-position (unwrap! (map-get? staker-positions {user-address: user-address}) 
                            ERR-INSUFFICIENT-STAKED-BALANCE))
    (user-staked-balance (get staked-balance user-position))
    (user-reward-checkpoint (get reward-checkpoint user-position))
    (last-stake (get last-stake-block user-position))
    (total-claimed (get total-rewards-claimed user-position))
  )
    ;; Verify correct reward token is being used
    (asserts! (is-eq (contract-of reward-token) 
                     (unwrap! (var-get reward-token-contract) ERR-CONTRACT-NOT-INITIALIZED)) 
              ERR-INVALID-REWARD-TOKEN)
    
    ;; Update rewards before calculating payout
    (match (recalculate-rewards)
      reward-update-success
        (let (
          (raw-reward-calculation (- (* user-staked-balance (var-get accumulated-rewards-per-token)) 
                                     (* user-reward-checkpoint calculation-precision)))
          (claimable-rewards (/ raw-reward-calculation calculation-precision))
        )
          ;; Prevent underflow in reward calculation
          (asserts! (>= claimable-rewards u0) ERR-ARITHMETIC-UNDERFLOW-DETECTED)
          
          ;; Ensure reward pool has sufficient balance
          (asserts! (>= (var-get reward-pool-balance) claimable-rewards) ERR-INSUFFICIENT-REWARD-POOL)
          
          ;; Update reward checkpoint to current state
          (map-set staker-positions 
            {user-address: user-address}
            {
              staked-balance: user-staked-balance,
              reward-checkpoint: (/ (* user-staked-balance (var-get accumulated-rewards-per-token)) 
                                   calculation-precision),
              last-stake-block: last-stake,
              total-rewards-claimed: (+ total-claimed claimable-rewards)
            }
          )
          
          ;; Decrease reward pool balance
          (var-set reward-pool-balance (- (var-get reward-pool-balance) claimable-rewards))
          
          ;; Transfer earned rewards to user
          (as-contract (contract-call? reward-token transfer claimable-rewards tx-sender 
                                      user-address none))
        )
      update-error (err update-error)
    )
  )
)

;; Emergency withdrawal function - allows users to withdraw without cooldown but forfeits rewards
(define-public (emergency-withdraw-all (staking-token <fungible-token-trait>))
  (let (
    (user-address tx-sender)
    (user-position (unwrap! (map-get? staker-positions {user-address: user-address}) 
                            ERR-INSUFFICIENT-STAKED-BALANCE))
    (withdrawal-amount (get staked-balance user-position))
  )
    ;; Ensure user has tokens staked
    (asserts! (> withdrawal-amount u0) ERR-INSUFFICIENT-STAKED-BALANCE)
    
    ;; Verify correct staking token is being used
    (asserts! (is-eq (contract-of staking-token) 
                     (unwrap! (var-get staking-token-contract) ERR-CONTRACT-NOT-INITIALIZED)) 
              ERR-INVALID-STAKING-TOKEN)
    
    ;; Record emergency withdrawal
    (map-set emergency-withdrawals
      {user-address: user-address}
      {withdrawal-block: block-height, amount-withdrawn: withdrawal-amount}
    )
    
    ;; Remove staker position (forfeiting all rewards)
    (map-delete staker-positions {user-address: user-address})
    
    ;; Decrease total staked amount in pool
    (var-set total-staked-amount (- (var-get total-staked-amount) withdrawal-amount))
    
    ;; Transfer tokens from contract back to user immediately
    (as-contract (contract-call? staking-token transfer withdrawal-amount tx-sender 
                                user-address none))
  )
)

;; Allows owner to deposit rewards into the reward pool
(define-public (fund-reward-pool (fund-amount uint) (reward-token <fungible-token-trait>))
  (begin
    ;; Verify caller is contract owner
    (asserts! (verify-owner-access) ERR-UNAUTHORIZED-ACCESS)
    
    ;; Validate fund amount is positive
    (asserts! (> fund-amount u0) ERR-INVALID-AMOUNT-PROVIDED)
    
    ;; Verify correct reward token is being used
    (asserts! (is-eq (contract-of reward-token) 
                     (unwrap! (var-get reward-token-contract) ERR-CONTRACT-NOT-INITIALIZED)) 
              ERR-INVALID-REWARD-TOKEN)
    
    ;; Increase reward pool balance
    (var-set reward-pool-balance (+ (var-get reward-pool-balance) fund-amount))
    
    ;; Transfer reward tokens from owner to contract
    (contract-call? reward-token transfer fund-amount tx-sender (as-contract tx-sender) none)
  )
)

;; Updates the reward distribution rate (owner-only function)
(define-public (configure-reward-rate (new-rate uint))
  (begin
    ;; Verify caller is contract owner
    (asserts! (verify-owner-access) ERR-UNAUTHORIZED-ACCESS)
    
    ;; Validate new rate is within acceptable bounds
    (asserts! (and (>= new-rate minimum-reward-rate) 
                   (<= new-rate maximum-reward-rate)) 
              ERR-INVALID-REWARD-RATE)
    
    ;; Update rewards before changing rate
    (match (recalculate-rewards)
      reward-update-success
        (begin
          (var-set rewards-per-block new-rate)
          (ok true)
        )
      update-error (err update-error)
    )
  )
)

;; Toggles emergency shutdown mode (owner-only function)
(define-public (toggle-emergency-shutdown)
  (begin
    ;; Verify caller is contract owner
    (asserts! (verify-owner-access) ERR-UNAUTHORIZED-ACCESS)
    
    ;; Toggle emergency shutdown state
    (var-set emergency-shutdown-active (not (var-get emergency-shutdown-active)))
    (ok (var-get emergency-shutdown-active))
  )
)

;; Updates the minimum stake amount requirement (owner-only function)
(define-public (set-minimum-stake-amount (new-minimum uint))
  (begin
    ;; Verify caller is contract owner
    (asserts! (verify-owner-access) ERR-UNAUTHORIZED-ACCESS)
    
    ;; Validate new minimum is positive
    (asserts! (> new-minimum u0) ERR-INVALID-AMOUNT-PROVIDED)
    
    ;; Update minimum stake amount
    (var-set minimum-stake-amount new-minimum)
    (ok true)
  )
)

;; Returns the current reward distribution rate per block
(define-read-only (get-current-reward-rate)
  (ok (var-get rewards-per-block))
)

;; Returns the total amount of tokens staked in the pool
(define-read-only (get-total-staked)
  (ok (var-get total-staked-amount))
)

;; Retrieves staking position information for a specific user
(define-read-only (get-user-position (user-address principal))
  (ok (map-get? staker-positions {user-address: user-address}))
)

;; Calculates and returns pending rewards for a user without claiming
(define-read-only (get-pending-rewards (user-address principal))
  (ok (calculate-pending-rewards user-address))
)

;; Returns the current emergency shutdown status
(define-read-only (get-emergency-shutdown-status)
  (ok (var-get emergency-shutdown-active))
)

;; Returns the minimum stake amount requirement
(define-read-only (get-minimum-stake-amount)
  (ok (var-get minimum-stake-amount))
)

;; Returns the current reward pool balance
(define-read-only (get-reward-pool-balance)
  (ok (var-get reward-pool-balance))
)

;; Retrieves emergency withdrawal information for a specific user
(define-read-only (get-emergency-withdrawal-info (user-address principal))
  (ok (map-get? emergency-withdrawals {user-address: user-address}))
)

;; Returns comprehensive contract statistics
(define-read-only (get-contract-stats)
  (ok {
    total-staked: (var-get total-staked-amount),
    reward-rate: (var-get rewards-per-block),
    accumulated-rewards: (var-get accumulated-rewards-per-token),
    reward-pool-balance: (var-get reward-pool-balance),
    emergency-shutdown: (var-get emergency-shutdown-active),
    minimum-stake: (var-get minimum-stake-amount)
  })
)