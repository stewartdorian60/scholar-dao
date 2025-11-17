;; ScholarDAO - Decentralized Scholarship Fund Smart Contract
;; A token-based education funding platform with community governance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-already-voted (err u105))
(define-constant err-invalid-status (err u106))
(define-constant err-pool-inactive (err u107))
(define-constant err-invalid-pool (err u108))
(define-constant err-application-not-pending (err u109))
(define-constant err-voting-closed (err u110))

;; Data Variables
(define-data-var pool-counter uint u0)
(define-data-var application-counter uint u0)
(define-data-var platform-fee-percentage uint u2) ;; 2% platform fee
(define-data-var total-platform-fees uint u0)
(define-data-var minimum-vote-threshold uint u3) ;; Minimum votes needed

;; Application Status
(define-constant status-pending u1)
(define-constant status-approved u2)
(define-constant status-rejected u3)
(define-constant status-disbursed u4)

;; Data Maps

;; Scholarship Pools
(define-map scholarship-pools
  { pool-id: uint }
  {
    creator: principal,
    pool-name: (string-ascii 100),
    total-funds: uint,
    available-funds: uint,
    min-scholarship: uint,
    max-scholarship: uint,
    active: bool,
    created-at: uint,
    total-applications: uint,
    approved-applications: uint
  }
)

;; Donor Contributions per Pool
(define-map pool-contributions
  { pool-id: uint, donor: principal }
  { amount: uint, timestamp: uint }
)

;; Total contributions by donor across all pools
(define-map donor-total-contributions
  { donor: principal }
  { total-amount: uint, pools-contributed: uint }
)

;; Student Applications
(define-map applications
  { application-id: uint }
  {
    pool-id: uint,
    student: principal,
    student-name: (string-ascii 100),
    requested-amount: uint,
    educational-goal: (string-ascii 500),
    status: uint,
    votes-for: uint,
    votes-against: uint,
    created-at: uint,
    processed-at: uint
  }
)

;; Votes on Applications
(define-map application-votes
  { application-id: uint, voter: principal }
  { vote: bool, weight: uint, timestamp: uint }
)

;; Student Profile
(define-map student-profiles
  { student: principal }
  {
    total-received: uint,
    applications-submitted: uint,
    applications-approved: uint,
    reputation-score: uint
  }
)

;; Pool Statistics
(define-map pool-statistics
  { pool-id: uint }
  {
    total-disbursed: uint,
    total-students-funded: uint,
    average-scholarship: uint
  }
)

;; Read-Only Functions

(define-read-only (get-pool (pool-id uint))
  (map-get? scholarship-pools { pool-id: pool-id })
)

(define-read-only (get-application (application-id uint))
  (map-get? applications { application-id: application-id })
)

(define-read-only (get-pool-contribution (pool-id uint) (donor principal))
  (map-get? pool-contributions { pool-id: pool-id, donor: donor })
)

(define-read-only (get-donor-contributions (donor principal))
  (map-get? donor-total-contributions { donor: donor })
)

(define-read-only (get-application-vote (application-id uint) (voter principal))
  (map-get? application-votes { application-id: application-id, voter: voter })
)

(define-read-only (get-student-profile (student principal))
  (map-get? student-profiles { student: student })
)

(define-read-only (get-pool-statistics (pool-id uint))
  (map-get? pool-statistics { pool-id: pool-id })
)

(define-read-only (get-pool-counter)
  (var-get pool-counter)
)

(define-read-only (get-application-counter)
  (var-get application-counter)
)

(define-read-only (get-platform-fee-percentage)
  (var-get platform-fee-percentage)
)

(define-read-only (get-total-platform-fees)
  (var-get total-platform-fees)
)

(define-read-only (calculate-vote-weight (pool-id uint) (voter principal))
  (let (
    (contribution (get-pool-contribution pool-id voter))
  )
    (match contribution
      contrib (/ (get amount contrib) u1000000) ;; 1 vote per 1 STX
      u0
    )
  )
)

;; Public Functions

;; Create a new scholarship pool
(define-public (create-pool 
  (pool-name (string-ascii 100))
  (initial-funds uint)
  (min-scholarship uint)
  (max-scholarship uint)
)
  (let (
    (new-pool-id (+ (var-get pool-counter) u1))
    (platform-fee (/ (* initial-funds (var-get platform-fee-percentage)) u100))
    (net-funds (- initial-funds platform-fee))
  )
    (asserts! (> initial-funds u0) err-invalid-amount)
    (asserts! (> min-scholarship u0) err-invalid-amount)
    (asserts! (<= min-scholarship max-scholarship) err-invalid-amount)
    
    ;; Transfer funds from creator
    (try! (stx-transfer? initial-funds tx-sender (as-contract tx-sender)))
    
    ;; Create pool
    (map-set scholarship-pools
      { pool-id: new-pool-id }
      {
        creator: tx-sender,
        pool-name: pool-name,
        total-funds: net-funds,
        available-funds: net-funds,
        min-scholarship: min-scholarship,
        max-scholarship: max-scholarship,
        active: true,
        created-at: burn-block-height,
        total-applications: u0,
        approved-applications: u0
      }
    )
    
    ;; Record creator contribution
    (map-set pool-contributions
      { pool-id: new-pool-id, donor: tx-sender }
      { amount: net-funds, timestamp: burn-block-height }
    )
    
    ;; Update donor totals
    (update-donor-totals tx-sender net-funds)
    
    ;; Initialize pool statistics
    (map-set pool-statistics
      { pool-id: new-pool-id }
      {
        total-disbursed: u0,
        total-students-funded: u0,
        average-scholarship: u0
      }
    )
    
    ;; Update platform fees
    (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee))
    (var-set pool-counter new-pool-id)
    
    (ok new-pool-id)
  )
)

;; Contribute to an existing pool
(define-public (contribute-to-pool (pool-id uint) (amount uint))
  (let (
    (pool (unwrap! (get-pool pool-id) err-not-found))
    (platform-fee (/ (* amount (var-get platform-fee-percentage)) u100))
    (net-amount (- amount platform-fee))
    (existing-contribution (get-pool-contribution pool-id tx-sender))
  )
    (asserts! (get active pool) err-pool-inactive)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Transfer funds
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update pool funds
    (map-set scholarship-pools
      { pool-id: pool-id }
      (merge pool {
        total-funds: (+ (get total-funds pool) net-amount),
        available-funds: (+ (get available-funds pool) net-amount)
      })
    )
    
    ;; Update contribution record
    (match existing-contribution
      contrib
        (map-set pool-contributions
          { pool-id: pool-id, donor: tx-sender }
          {
            amount: (+ (get amount contrib) net-amount),
            timestamp: burn-block-height
          }
        )
      (map-set pool-contributions
        { pool-id: pool-id, donor: tx-sender }
        { amount: net-amount, timestamp: burn-block-height }
      )
    )
    
    ;; Update donor totals
    (update-donor-totals tx-sender net-amount)
    
    ;; Update platform fees
    (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee))
    
    (ok true)
  )
)

;; Submit scholarship application
(define-public (submit-application
  (pool-id uint)
  (student-name (string-ascii 100))
  (requested-amount uint)
  (educational-goal (string-ascii 500))
)
  (let (
    (pool (unwrap! (get-pool pool-id) err-not-found))
    (new-app-id (+ (var-get application-counter) u1))
  )
    (asserts! (get active pool) err-pool-inactive)
    (asserts! (>= requested-amount (get min-scholarship pool)) err-invalid-amount)
    (asserts! (<= requested-amount (get max-scholarship pool)) err-invalid-amount)
    (asserts! (<= requested-amount (get available-funds pool)) err-insufficient-funds)
    
    ;; Create application
    (map-set applications
      { application-id: new-app-id }
      {
        pool-id: pool-id,
        student: tx-sender,
        student-name: student-name,
        requested-amount: requested-amount,
        educational-goal: educational-goal,
        status: status-pending,
        votes-for: u0,
        votes-against: u0,
        created-at: burn-block-height,
        processed-at: u0
      }
    )
    
    ;; Update pool application count
    (map-set scholarship-pools
      { pool-id: pool-id }
      (merge pool {
        total-applications: (+ (get total-applications pool) u1)
      })
    )
    
    ;; Update student profile
    (update-student-profile tx-sender u0 u1 u0)
    
    (var-set application-counter new-app-id)
    (ok new-app-id)
  )
)

;; Vote on application
(define-public (vote-on-application (application-id uint) (vote-for bool))
  (let (
    (app (unwrap! (get-application application-id) err-not-found))
    (pool-id (get pool-id app))
    (vote-weight (calculate-vote-weight pool-id tx-sender))
    (existing-vote (get-application-vote application-id tx-sender))
  )
    (asserts! (is-eq (get status app) status-pending) err-application-not-pending)
    (asserts! (> vote-weight u0) err-unauthorized)
    (asserts! (is-none existing-vote) err-already-voted)
    
    ;; Record vote
    (map-set application-votes
      { application-id: application-id, voter: tx-sender }
      { vote: vote-for, weight: vote-weight, timestamp: burn-block-height }
    )
    
    ;; Update application vote counts
    (map-set applications
      { application-id: application-id }
      (merge app {
        votes-for: (if vote-for 
          (+ (get votes-for app) vote-weight)
          (get votes-for app)
        ),
        votes-against: (if vote-for
          (get votes-against app)
          (+ (get votes-against app) vote-weight)
        )
      })
    )
    
    (ok true)
  )
)

;; Process application (approve or reject based on votes)
(define-public (process-application (application-id uint))
  (let (
    (app (unwrap! (get-application application-id) err-not-found))
    (pool (unwrap! (get-pool (get pool-id app)) err-not-found))
    (total-votes (+ (get votes-for app) (get votes-against app)))
    (approved (and 
      (>= total-votes (var-get minimum-vote-threshold))
      (> (get votes-for app) (get votes-against app))
    ))
  )
    (asserts! (is-eq (get status app) status-pending) err-application-not-pending)
    (asserts! (or (is-eq tx-sender (get creator pool)) (is-eq tx-sender contract-owner)) err-unauthorized)
    
    (if approved
      ;; Approve application
      (begin
        (map-set applications
          { application-id: application-id }
          (merge app {
            status: status-approved,
            processed-at: burn-block-height
          })
        )
        
        ;; Update pool
        (map-set scholarship-pools
          { pool-id: (get pool-id app) }
          (merge pool {
            approved-applications: (+ (get approved-applications pool) u1)
          })
        )
        
        (ok true)
      )
      ;; Reject application
      (begin
        (map-set applications
          { application-id: application-id }
          (merge app {
            status: status-rejected,
            processed-at: burn-block-height
          })
        )
        (ok false)
      )
    )
  )
)

;; Disburse funds to approved application
(define-public (disburse-scholarship (application-id uint))
  (let (
    (app (unwrap! (get-application application-id) err-not-found))
    (pool (unwrap! (get-pool (get pool-id app)) err-not-found))
    (pool-stats (default-to 
      { total-disbursed: u0, total-students-funded: u0, average-scholarship: u0 }
      (get-pool-statistics (get pool-id app))
    ))
  )
    (asserts! (is-eq (get status app) status-approved) err-invalid-status)
    (asserts! (or (is-eq tx-sender (get creator pool)) (is-eq tx-sender contract-owner)) err-unauthorized)
    (asserts! (>= (get available-funds pool) (get requested-amount app)) err-insufficient-funds)
    
    ;; Transfer funds to student
    (try! (as-contract (stx-transfer? (get requested-amount app) tx-sender (get student app))))
    
    ;; Update application status
    (map-set applications
      { application-id: application-id }
      (merge app { status: status-disbursed })
    )
    
    ;; Update pool available funds
    (map-set scholarship-pools
      { pool-id: (get pool-id app) }
      (merge pool {
        available-funds: (- (get available-funds pool) (get requested-amount app))
      })
    )
    
    ;; Update pool statistics
    (let (
      (new-total-disbursed (+ (get total-disbursed pool-stats) (get requested-amount app)))
      (new-students-funded (+ (get total-students-funded pool-stats) u1))
    )
      (map-set pool-statistics
        { pool-id: (get pool-id app) }
        {
          total-disbursed: new-total-disbursed,
          total-students-funded: new-students-funded,
          average-scholarship: (/ new-total-disbursed new-students-funded)
        }
      )
    )
    
    ;; Update student profile
    (update-student-profile (get student app) (get requested-amount app) u0 u1)
    
    (ok true)
  )
)

;; Deactivate pool
(define-public (deactivate-pool (pool-id uint))
  (let (
    (pool (unwrap! (get-pool pool-id) err-not-found))
  )
    (asserts! (is-eq tx-sender (get creator pool)) err-unauthorized)
    
    (map-set scholarship-pools
      { pool-id: pool-id }
      (merge pool { active: false })
    )
    
    (ok true)
  )
)

;; Reactivate pool
(define-public (reactivate-pool (pool-id uint))
  (let (
    (pool (unwrap! (get-pool pool-id) err-not-found))
  )
    (asserts! (is-eq tx-sender (get creator pool)) err-unauthorized)
    
    (map-set scholarship-pools
      { pool-id: pool-id }
      (merge pool { active: true })
    )
    
    (ok true)
  )
)

;; Admin function to update platform fee
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u10) err-invalid-amount) ;; Max 10%
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

;; Admin function to update minimum vote threshold
(define-public (set-minimum-vote-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set minimum-vote-threshold new-threshold)
    (ok true)
  )
)

;; Withdraw platform fees (owner only)
(define-public (withdraw-platform-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount (var-get total-platform-fees)) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (var-set total-platform-fees (- (var-get total-platform-fees) amount))
    
    (ok true)
  )
)

;; Private Functions

(define-private (update-donor-totals (donor principal) (amount uint))
  (let (
    (existing (get-donor-contributions donor))
  )
    (match existing
      record
        (map-set donor-total-contributions
          { donor: donor }
          {
            total-amount: (+ (get total-amount record) amount),
            pools-contributed: (get pools-contributed record)
          }
        )
      (map-set donor-total-contributions
        { donor: donor }
        { total-amount: amount, pools-contributed: u1 }
      )
    )
  )
)

(define-private (update-student-profile 
  (student principal) 
  (received-amount uint) 
  (new-application uint)
  (approved-application uint)
)
  (let (
    (existing (get-student-profile student))
  )
    (match existing
      profile
        (map-set student-profiles
          { student: student }
          {
            total-received: (+ (get total-received profile) received-amount),
            applications-submitted: (+ (get applications-submitted profile) new-application),
            applications-approved: (+ (get applications-approved profile) approved-application),
            reputation-score: (calculate-reputation-score 
              (+ (get applications-submitted profile) new-application)
              (+ (get applications-approved profile) approved-application)
            )
          }
        )
      (map-set student-profiles
        { student: student }
        {
          total-received: received-amount,
          applications-submitted: new-application,
          applications-approved: approved-application,
          reputation-score: u0
        }
      )
    )
  )
)

(define-private (calculate-reputation-score (total-apps uint) (approved-apps uint))
  (if (is-eq total-apps u0)
    u0
    (/ (* approved-apps u100) total-apps)
  )
)

;; title: scholar-fund
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

