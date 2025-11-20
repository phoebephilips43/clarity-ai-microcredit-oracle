;; title: credit-score-computation
;; version: 1.0.0
;; summary: AI-assisted credit scoring for microlending based on on-chain behavior
;; description: Generates decentralized credit scores using repayment history, 
;;              staking behavior, community endorsements, and risk pool exposure

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-invalid-score (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-insufficient-stake (err u106))

;; Score weight percentages (total = 100)
(define-constant repayment-weight u40)
(define-constant staking-weight u25)
(define-constant endorsement-weight u20)
(define-constant risk-pool-weight u15)

;; Minimum thresholds
(define-constant min-stake-amount u1000000) ;; 1 STX in microSTX
(define-constant min-endorsement-stake u500000) ;; 0.5 STX
(define-constant max-score u1000) ;; Maximum credit score

;; Data Variables
(define-data-var total-users uint u0)
(define-data-var total-endorsements uint u0)
(define-data-var protocol-enabled bool true)

;; Data Maps

;; User profile with complete credit history
(define-map user-profiles
  principal
  {
    total-loans: uint,
    repaid-loans: uint,
    defaulted-loans: uint,
    total-borrowed: uint,
    total-repaid: uint,
    staked-amount: uint,
    risk-pool-contribution: uint,
    credit-score: uint,
    account-age: uint,
    last-updated: uint
  }
)

;; Community endorsements tracking
(define-map endorsements
  { endorser: principal, endorsed: principal }
  {
    stake-amount: uint,
    endorsement-date: uint,
    active: bool
  }
)

;; Endorsement count per user
(define-map endorsement-count
  principal
  uint
)

;; Repayment history records
(define-map repayment-records
  { borrower: principal, loan-id: uint }
  {
    amount: uint,
    repaid: bool,
    due-date: uint,
    paid-date: uint,
    on-time: bool
  }
)

;; Risk pool participation
(define-map risk-pool-members
  principal
  {
    contribution: uint,
    rewards-earned: uint,
    claims-paid: uint,
    join-date: uint
  }
)

;; Public Functions

;; Initialize or update user profile
(define-public (register-user)
  (let
    (
      (caller tx-sender)
      (existing-profile (map-get? user-profiles caller))
    )
    (if (is-none existing-profile)
      (begin
        (map-set user-profiles caller {
          total-loans: u0,
          repaid-loans: u0,
          defaulted-loans: u0,
          total-borrowed: u0,
          total-repaid: u0,
          staked-amount: u0,
          risk-pool-contribution: u0,
          credit-score: u500, ;; Starting score
          account-age: stacks-block-height,
          last-updated: stacks-block-height
        })
        (var-set total-users (+ (var-get total-users) u1))
        (ok true)
      )
      (ok true) ;; Already registered
    )
  )
)

;; Record loan repayment
(define-public (record-repayment (loan-id uint) (amount uint) (on-time bool))
  (let
    (
      (caller tx-sender)
      (profile (unwrap! (map-get? user-profiles caller) err-not-found))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (map-set repayment-records { borrower: caller, loan-id: loan-id } {
      amount: amount,
      repaid: true,
      due-date: stacks-block-height,
      paid-date: stacks-block-height,
      on-time: on-time
    })
    (map-set user-profiles caller (merge profile {
      repaid-loans: (+ (get repaid-loans profile) u1),
      total-repaid: (+ (get total-repaid profile) amount),
      last-updated: stacks-block-height
    }))
    (compute-credit-score caller)
  )
)

;; Record loan default
(define-public (record-default (loan-id uint) (amount uint))
  (let
    (
      (caller tx-sender)
      (profile (unwrap! (map-get? user-profiles caller) err-not-found))
    )
    (map-set user-profiles caller (merge profile {
      defaulted-loans: (+ (get defaulted-loans profile) u1),
      last-updated: stacks-block-height
    }))
    (compute-credit-score caller)
  )
)

;; Stake tokens to improve credit score
(define-public (stake-tokens (amount uint))
  (let
    (
      (caller tx-sender)
      (profile (unwrap! (map-get? user-profiles caller) err-not-found))
    )
    (asserts! (>= amount min-stake-amount) err-insufficient-stake)
    (map-set user-profiles caller (merge profile {
      staked-amount: (+ (get staked-amount profile) amount),
      last-updated: stacks-block-height
    }))
    (compute-credit-score caller)
  )
)

;; Endorse another user (requires stake)
(define-public (endorse-user (endorsed principal) (stake uint))
  (let
    (
      (endorser tx-sender)
      (endorsed-profile (unwrap! (map-get? user-profiles endorsed) err-not-found))
      (current-count (default-to u0 (map-get? endorsement-count endorsed)))
    )
    (asserts! (>= stake min-endorsement-stake) err-insufficient-stake)
    (asserts! (not (is-eq endorser endorsed)) err-unauthorized)
    (map-set endorsements { endorser: endorser, endorsed: endorsed } {
      stake-amount: stake,
      endorsement-date: stacks-block-height,
      active: true
    })
    (map-set endorsement-count endorsed (+ current-count u1))
    (var-set total-endorsements (+ (var-get total-endorsements) u1))
    (compute-credit-score endorsed)
  )
)

;; Join risk pool
(define-public (join-risk-pool (contribution uint))
  (let
    (
      (caller tx-sender)
      (profile (unwrap! (map-get? user-profiles caller) err-not-found))
    )
    (asserts! (> contribution u0) err-invalid-amount)
    (map-set risk-pool-members caller {
      contribution: contribution,
      rewards-earned: u0,
      claims-paid: u0,
      join-date: stacks-block-height
    })
    (map-set user-profiles caller (merge profile {
      risk-pool-contribution: contribution,
      last-updated: stacks-block-height
    }))
    (compute-credit-score caller)
  )
)

;; Compute credit score based on all factors
(define-public (compute-credit-score (user principal))
  (let
    (
      (profile (unwrap! (map-get? user-profiles user) err-not-found))
      (repayment-score (calculate-repayment-score profile))
      (staking-score (calculate-staking-score profile))
      (endorsement-score (calculate-endorsement-score user))
      (risk-pool-score (calculate-risk-pool-score profile))
      (total-score (+ (+ (+ repayment-score staking-score) endorsement-score) risk-pool-score))
    )
    (map-set user-profiles user (merge profile {
      credit-score: total-score,
      last-updated: stacks-block-height
    }))
    (ok total-score)
  )
)

;; Read-only Functions

;; Get user credit score
(define-read-only (get-credit-score (user principal))
  (ok (get credit-score (unwrap! (map-get? user-profiles user) err-not-found)))
)

;; Get full user profile
(define-read-only (get-user-profile (user principal))
  (ok (unwrap! (map-get? user-profiles user) err-not-found))
)

;; Get endorsement count
(define-read-only (get-endorsement-count (user principal))
  (ok (default-to u0 (map-get? endorsement-count user)))
)

;; Get endorsement details
(define-read-only (get-endorsement (endorser principal) (endorsed principal))
  (ok (map-get? endorsements { endorser: endorser, endorsed: endorsed }))
)

;; Get protocol statistics
(define-read-only (get-protocol-stats)
  (ok {
    total-users: (var-get total-users),
    total-endorsements: (var-get total-endorsements),
    protocol-enabled: (var-get protocol-enabled)
  })
)

;; Private Functions

;; Calculate repayment component (40% weight)
(define-private (calculate-repayment-score (profile (tuple (total-loans uint) (repaid-loans uint) (defaulted-loans uint) (total-borrowed uint) (total-repaid uint) (staked-amount uint) (risk-pool-contribution uint) (credit-score uint) (account-age uint) (last-updated uint))))
  (let
    (
      (total (get total-loans profile))
      (repaid (get repaid-loans profile))
      (defaulted (get defaulted-loans profile))
    )
    (if (is-eq total u0)
      u200 ;; Default score component
      (/ (* (/ (* repaid u100) (+ total u1)) repayment-weight) u100)
    )
  )
)

;; Calculate staking component (25% weight)
(define-private (calculate-staking-score (profile (tuple (total-loans uint) (repaid-loans uint) (defaulted-loans uint) (total-borrowed uint) (total-repaid uint) (staked-amount uint) (risk-pool-contribution uint) (credit-score uint) (account-age uint) (last-updated uint))))
  (let
    (
      (staked (get staked-amount profile))
    )
    (if (>= staked (* min-stake-amount u10))
      (/ (* max-score staking-weight) u100)
      (/ (* (/ (* staked u100) (* min-stake-amount u10)) staking-weight) u100)
    )
  )
)

;; Calculate endorsement component (20% weight)
(define-private (calculate-endorsement-score (user principal))
  (let
    (
      (count (default-to u0 (map-get? endorsement-count user)))
    )
    (if (>= count u10)
      (/ (* max-score endorsement-weight) u100)
      (/ (* (/ (* count u100) u10) endorsement-weight) u100)
    )
  )
)

;; Calculate risk pool component (15% weight)
(define-private (calculate-risk-pool-score (profile (tuple (total-loans uint) (repaid-loans uint) (defaulted-loans uint) (total-borrowed uint) (total-repaid uint) (staked-amount uint) (risk-pool-contribution uint) (credit-score uint) (account-age uint) (last-updated uint))))
  (let
    (
      (contribution (get risk-pool-contribution profile))
    )
    (if (>= contribution (* min-stake-amount u5))
      (/ (* max-score risk-pool-weight) u100)
      (/ (* (/ (* contribution u100) (* min-stake-amount u5)) risk-pool-weight) u100)
    )
  )
)
