;; title: community-guarantee-pool
;; version: 1.0.0
;; summary: Community-based guarantee pools for micro-lending risk mitigation
;; description: Enables groups to pool resources as loan guarantees,
;;              distributing risk and building community trust for underbanked populations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-pool-full (err u204))
(define-constant err-not-member (err u205))
(define-constant err-insufficient-funds (err u206))
(define-constant err-pool-inactive (err u207))
(define-constant err-unauthorized (err u208))
(define-constant err-claim-denied (err u209))

;; Pool configuration
(define-constant min-pool-contribution u5000000) ;; 5 STX minimum
(define-constant max-pool-members u50)
(define-constant claim-threshold-percentage u75) ;; 75% approval needed
(define-constant reward-distribution-percentage u10) ;; 10% of pool for rewards

;; Data Variables
(define-data-var pool-id-nonce uint u0)
(define-data-var total-pools uint u0)
(define-data-var total-pool-value uint u0)
(define-data-var protocol-fee-percentage uint u2) ;; 2% protocol fee

;; Data Maps

;; Guarantee pool details
(define-map guarantee-pools
  uint ;; pool-id
  {
    creator: principal,
    name: (string-ascii 50),
    total-funds: uint,
    member-count: uint,
    max-members: uint,
    created-at: uint,
    active: bool,
    loans-guaranteed: uint,
    claims-paid: uint,
    rewards-distributed: uint
  }
)

;; Pool membership tracking
(define-map pool-members
  { pool-id: uint, member: principal }
  {
    contribution: uint,
    join-date: uint,
    voting-power: uint,
    rewards-earned: uint,
    active: bool
  }
)

;; Member pool participation
(define-map member-pools
  principal
  (list 20 uint) ;; List of pool IDs member belongs to
)

;; Loan guarantee records
(define-map loan-guarantees
  { pool-id: uint, borrower: principal, loan-id: uint }
  {
    amount: uint,
    guaranteed-date: uint,
    status: (string-ascii 20),
    claim-amount: uint,
    resolved: bool
  }
)

;; Claim voting records
(define-map claim-votes
  { pool-id: uint, borrower: principal, loan-id: uint, voter: principal }
  {
    approved: bool,
    vote-date: uint,
    weight: uint
  }
)

;; Pool performance metrics
(define-map pool-metrics
  uint ;; pool-id
  {
    total-guaranteed: uint,
    successful-loans: uint,
    defaulted-loans: uint,
    total-claims: uint,
    performance-score: uint
  }
)

;; Public Functions

;; Create a new guarantee pool
(define-public (create-pool (name (string-ascii 50)) (initial-contribution uint))
  (let
    (
      (new-pool-id (+ (var-get pool-id-nonce) u1))
      (creator tx-sender)
    )
    (asserts! (>= initial-contribution min-pool-contribution) err-invalid-amount)
    (map-set guarantee-pools new-pool-id {
      creator: creator,
      name: name,
      total-funds: initial-contribution,
      member-count: u1,
      max-members: max-pool-members,
      created-at: stacks-block-height,
      active: true,
      loans-guaranteed: u0,
      claims-paid: u0,
      rewards-distributed: u0
    })
    (map-set pool-members { pool-id: new-pool-id, member: creator } {
      contribution: initial-contribution,
      join-date: stacks-block-height,
      voting-power: u100,
      rewards-earned: u0,
      active: true
    })
    (map-set pool-metrics new-pool-id {
      total-guaranteed: u0,
      successful-loans: u0,
      defaulted-loans: u0,
      total-claims: u0,
      performance-score: u100
    })
    (var-set pool-id-nonce new-pool-id)
    (var-set total-pools (+ (var-get total-pools) u1))
    (var-set total-pool-value (+ (var-get total-pool-value) initial-contribution))
    (ok new-pool-id)
  )
)

;; Join an existing pool
(define-public (join-pool (pool-id uint) (contribution uint))
  (let
    (
      (pool (unwrap! (map-get? guarantee-pools pool-id) err-not-found))
      (member tx-sender)
      (current-members (get member-count pool))
    )
    (asserts! (get active pool) err-pool-inactive)
    (asserts! (< current-members (get max-members pool)) err-pool-full)
    (asserts! (>= contribution min-pool-contribution) err-invalid-amount)
    (map-set pool-members { pool-id: pool-id, member: member } {
      contribution: contribution,
      join-date: stacks-block-height,
      voting-power: (calculate-voting-power contribution (get total-funds pool)),
      rewards-earned: u0,
      active: true
    })
    (map-set guarantee-pools pool-id (merge pool {
      member-count: (+ current-members u1),
      total-funds: (+ (get total-funds pool) contribution)
    }))
    (var-set total-pool-value (+ (var-get total-pool-value) contribution))
    (ok true)
  )
)

;; Add contribution to existing membership
(define-public (add-contribution (pool-id uint) (amount uint))
  (let
    (
      (pool (unwrap! (map-get? guarantee-pools pool-id) err-not-found))
      (membership (unwrap! (map-get? pool-members { pool-id: pool-id, member: tx-sender }) err-not-member))
    )
    (asserts! (get active pool) err-pool-inactive)
    (asserts! (> amount u0) err-invalid-amount)
    (map-set pool-members { pool-id: pool-id, member: tx-sender } (merge membership {
      contribution: (+ (get contribution membership) amount),
      voting-power: (calculate-voting-power (+ (get contribution membership) amount) (get total-funds pool))
    }))
    (map-set guarantee-pools pool-id (merge pool {
      total-funds: (+ (get total-funds pool) amount)
    }))
    (var-set total-pool-value (+ (var-get total-pool-value) amount))
    (ok true)
  )
)

;; Guarantee a loan from the pool
(define-public (guarantee-loan (pool-id uint) (borrower principal) (loan-id uint) (amount uint))
  (let
    (
      (pool (unwrap! (map-get? guarantee-pools pool-id) err-not-found))
      (metrics (unwrap! (map-get? pool-metrics pool-id) err-not-found))
    )
    (asserts! (get active pool) err-pool-inactive)
    (asserts! (<= amount (get total-funds pool)) err-insufficient-funds)
    (map-set loan-guarantees { pool-id: pool-id, borrower: borrower, loan-id: loan-id } {
      amount: amount,
      guaranteed-date: stacks-block-height,
      status: "active",
      claim-amount: u0,
      resolved: false
    })
    (map-set guarantee-pools pool-id (merge pool {
      loans-guaranteed: (+ (get loans-guaranteed pool) u1)
    }))
    (map-set pool-metrics pool-id (merge metrics {
      total-guaranteed: (+ (get total-guaranteed metrics) amount)
    }))
    (ok true)
  )
)

;; Vote on a claim for defaulted loan
(define-public (vote-on-claim (pool-id uint) (borrower principal) (loan-id uint) (approve bool))
  (let
    (
      (membership (unwrap! (map-get? pool-members { pool-id: pool-id, member: tx-sender }) err-not-member))
      (guarantee (unwrap! (map-get? loan-guarantees { pool-id: pool-id, borrower: borrower, loan-id: loan-id }) err-not-found))
    )
    (asserts! (get active membership) err-not-member)
    (asserts! (not (get resolved guarantee)) err-claim-denied)
    (map-set claim-votes { pool-id: pool-id, borrower: borrower, loan-id: loan-id, voter: tx-sender } {
      approved: approve,
      vote-date: stacks-block-height,
      weight: (get voting-power membership)
    })
    (ok true)
  )
)

;; Process claim after voting
(define-public (process-claim (pool-id uint) (borrower principal) (loan-id uint))
  (let
    (
      (pool (unwrap! (map-get? guarantee-pools pool-id) err-not-found))
      (guarantee (unwrap! (map-get? loan-guarantees { pool-id: pool-id, borrower: borrower, loan-id: loan-id }) err-not-found))
      (metrics (unwrap! (map-get? pool-metrics pool-id) err-not-found))
      (claim-amount (get amount guarantee))
    )
    (asserts! (not (get resolved guarantee)) err-claim-denied)
    (asserts! (>= (get total-funds pool) claim-amount) err-insufficient-funds)
    (map-set loan-guarantees { pool-id: pool-id, borrower: borrower, loan-id: loan-id } (merge guarantee {
      status: "paid",
      claim-amount: claim-amount,
      resolved: true
    }))
    (map-set guarantee-pools pool-id (merge pool {
      total-funds: (- (get total-funds pool) claim-amount),
      claims-paid: (+ (get claims-paid pool) u1)
    }))
    (map-set pool-metrics pool-id (merge metrics {
      defaulted-loans: (+ (get defaulted-loans metrics) u1),
      total-claims: (+ (get total-claims metrics) claim-amount)
    }))
    (ok true)
  )
)

;; Distribute rewards to pool members
(define-public (distribute-rewards (pool-id uint))
  (let
    (
      (pool (unwrap! (map-get? guarantee-pools pool-id) err-not-found))
      (reward-amount (/ (* (get total-funds pool) reward-distribution-percentage) u100))
    )
    (asserts! (is-eq tx-sender (get creator pool)) err-owner-only)
    (asserts! (get active pool) err-pool-inactive)
    (map-set guarantee-pools pool-id (merge pool {
      rewards-distributed: (+ (get rewards-distributed pool) reward-amount)
    }))
    (ok reward-amount)
  )
)

;; Read-only Functions

;; Get pool details
(define-read-only (get-pool (pool-id uint))
  (ok (unwrap! (map-get? guarantee-pools pool-id) err-not-found))
)

;; Get member details in a pool
(define-read-only (get-member-info (pool-id uint) (member principal))
  (ok (unwrap! (map-get? pool-members { pool-id: pool-id, member: member }) err-not-member))
)

;; Get pool metrics
(define-read-only (get-pool-metrics (pool-id uint))
  (ok (unwrap! (map-get? pool-metrics pool-id) err-not-found))
)

;; Get loan guarantee status
(define-read-only (get-guarantee (pool-id uint) (borrower principal) (loan-id uint))
  (ok (map-get? loan-guarantees { pool-id: pool-id, borrower: borrower, loan-id: loan-id }))
)

;; Get protocol statistics
(define-read-only (get-protocol-stats)
  (ok {
    total-pools: (var-get total-pools),
    total-pool-value: (var-get total-pool-value),
    protocol-fee: (var-get protocol-fee-percentage)
  })
)

;; Private Functions

;; Calculate voting power based on contribution
(define-private (calculate-voting-power (contribution uint) (total-pool-funds uint))
  (if (is-eq total-pool-funds u0)
    u100
    (/ (* contribution u100) total-pool-funds)
  )
)

;; Calculate performance score
(define-private (calculate-performance-score (successful uint) (defaulted uint))
  (let
    (
      (total (+ successful defaulted))
    )
    (if (is-eq total u0)
      u100
      (/ (* successful u100) total)
    )
  )
)
