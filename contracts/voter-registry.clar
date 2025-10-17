;; VoteSafe Voter Registry Contract
;; Handles secure voter registration and ID verification for anti-fraud voting system

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_ALREADY_REGISTERED (err u101))
(define-constant ERR_INVALID_ID (err u102))
(define-constant ERR_VERIFICATION_FAILED (err u103))
(define-constant ERR_VOTER_NOT_FOUND (err u104))
(define-constant ERR_INVALID_STATUS (err u105))
(define-constant ERR_REGISTRATION_CLOSED (err u106))
(define-constant ERR_INSUFFICIENT_DATA (err u107))
(define-constant ERR_ID_ALREADY_USED (err u108))
(define-constant ERR_INVALID_ADDRESS (err u109))

;; Status constants
(define-constant STATUS_PENDING "pending")
(define-constant STATUS_VERIFIED "verified")
(define-constant STATUS_REJECTED "rejected")
(define-constant STATUS_SUSPENDED "suspended")

;; Admin address - contract deployer
(define-data-var contract-admin principal tx-sender)
(define-data-var registration-open bool true)
(define-data-var total-registered uint u0)
(define-data-var total-verified uint u0)
(define-data-var verification-fee uint u1000000) ;; 1 STX in microSTX

;; Data maps for voter information
(define-map voters
  principal
  {
    full-name: (string-ascii 100),
    id-number: (string-ascii 50),
    date-of-birth: (string-ascii 20),
    address: (string-ascii 200),
    phone: (string-ascii 20),
    email: (string-ascii 100),
    verification-status: (string-ascii 20),
    registration-date: uint,
    verification-date: uint,
    voting-eligibility: bool,
    registration-hash: (buff 32)
  }
)

;; Map to prevent duplicate ID numbers
(define-map id-numbers-used (string-ascii 50) bool)

;; Map for verification attempts and fraud tracking
(define-map verification-attempts
  principal
  {
    attempts: uint,
    last-attempt: uint,
    blocked-until: uint
  }
)

;; Map for admin verifiers (election officials)
(define-map authorized-verifiers principal bool)

;; Registration statistics tracking
(define-map daily-registrations uint uint)
(define-map monthly-registrations uint uint)

;; PUBLIC FUNCTIONS

;; Register a new voter with comprehensive information
(define-public (register-voter 
  (full-name (string-ascii 100))
  (id-number (string-ascii 50))
  (date-of-birth (string-ascii 20))
  (address (string-ascii 200))
  (phone (string-ascii 20))
  (email (string-ascii 100))
  (registration-hash (buff 32))
)
  (let 
    (
      (voter-principal tx-sender)
      (current-block-height stacks-block-height)
      (today (/ current-block-height u144)) ;; Approximate blocks per day
      (this-month (/ current-block-height u4320)) ;; Approximate blocks per month
    )
    ;; Check if registration is open
    (asserts! (var-get registration-open) ERR_REGISTRATION_CLOSED)
    
    ;; Validate input data
    (asserts! (> (len full-name) u0) ERR_INSUFFICIENT_DATA)
    (asserts! (> (len id-number) u0) ERR_INSUFFICIENT_DATA)
    (asserts! (> (len date-of-birth) u0) ERR_INSUFFICIENT_DATA)
    
    ;; Check if voter is already registered
    (asserts! (is-none (map-get? voters voter-principal)) ERR_ALREADY_REGISTERED)
    
    ;; Check if ID number is already used
    (asserts! (is-none (map-get? id-numbers-used id-number)) ERR_ID_ALREADY_USED)
    
    ;; Register the voter
    (map-set voters voter-principal {
      full-name: full-name,
      id-number: id-number,
      date-of-birth: date-of-birth,
      address: address,
      phone: phone,
      email: email,
      verification-status: STATUS_PENDING,
      registration-date: current-block-height,
      verification-date: u0,
      voting-eligibility: false,
      registration-hash: registration-hash
    })
    
    ;; Mark ID number as used
    (map-set id-numbers-used id-number true)
    
    ;; Initialize verification attempts
    (map-set verification-attempts voter-principal {
      attempts: u0,
      last-attempt: u0,
      blocked-until: u0
    })
    
    ;; Update statistics
    (var-set total-registered (+ (var-get total-registered) u1))
    (map-set daily-registrations today 
      (+ (default-to u0 (map-get? daily-registrations today)) u1))
    (map-set monthly-registrations this-month
      (+ (default-to u0 (map-get? monthly-registrations this-month)) u1))
    
    (ok voter-principal)
  )
)

;; Submit verification documents (admin function)
(define-public (verify-voter-id 
  (voter-principal principal)
  (verification-approved bool)
  (verification-notes (string-ascii 200))
)
  (let 
    (
      (verifier tx-sender)
      (voter-data (unwrap! (map-get? voters voter-principal) ERR_VOTER_NOT_FOUND))
      (current-block-height stacks-block-height)
    )
    ;; Check if caller is authorized verifier or admin
    (asserts! (or 
      (is-eq verifier (var-get contract-admin))
      (default-to false (map-get? authorized-verifiers verifier))
    ) ERR_UNAUTHORIZED)
    
    ;; Check if voter is in pending status
    (asserts! (is-eq (get verification-status voter-data) STATUS_PENDING) ERR_INVALID_STATUS)
    
    ;; Update voter verification status
    (map-set voters voter-principal (merge voter-data {
      verification-status: (if verification-approved STATUS_VERIFIED STATUS_REJECTED),
      verification-date: current-block-height,
      voting-eligibility: verification-approved
    }))
    
    ;; Update verified count if approved
    (if verification-approved
      (var-set total-verified (+ (var-get total-verified) u1))
      true
    )
    
    (ok verification-approved)
  )
)

;; Update voter information (for corrections)
(define-public (update-voter-info
  (field-name (string-ascii 20))
  (new-value (string-ascii 200))
)
  (let 
    (
      (voter-principal tx-sender)
      (voter-data (unwrap! (map-get? voters voter-principal) ERR_VOTER_NOT_FOUND))
    )
    ;; Only allow updates if not yet verified
    (asserts! (not (is-eq (get verification-status voter-data) STATUS_VERIFIED)) ERR_INVALID_STATUS)
    
    ;; Update based on field name - simplified for this example
    (if (is-eq field-name "address")
      (map-set voters voter-principal (merge voter-data { address: new-value }))
      (if (is-eq field-name "phone")
        (map-set voters voter-principal (merge voter-data { phone: (unwrap-panic (as-max-len? new-value u20)) }))
        (if (is-eq field-name "email")
          (map-set voters voter-principal (merge voter-data { email: (unwrap-panic (as-max-len? new-value u100)) }))
          false
        )
      )
    )
    
    (ok true)
  )
)

;; Suspend a voter (admin function)
(define-public (suspend-voter (voter-principal principal))
  (let 
    (
      (admin tx-sender)
      (voter-data (unwrap! (map-get? voters voter-principal) ERR_VOTER_NOT_FOUND))
    )
    ;; Only admin can suspend
    (asserts! (is-eq admin (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    ;; Update status to suspended
    (map-set voters voter-principal (merge voter-data {
      verification-status: STATUS_SUSPENDED,
      voting-eligibility: false
    }))
    
    (ok true)
  )
)

;; Add authorized verifier (admin function)
(define-public (add-verifier (verifier principal))
  (let 
    (
      (admin tx-sender)
    )
    ;; Only admin can add verifiers
    (asserts! (is-eq admin (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    ;; Add verifier
    (map-set authorized-verifiers verifier true)
    
    (ok true)
  )
)

;; Remove authorized verifier (admin function)
(define-public (remove-verifier (verifier principal))
  (let 
    (
      (admin tx-sender)
    )
    ;; Only admin can remove verifiers
    (asserts! (is-eq admin (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    ;; Remove verifier
    (map-delete authorized-verifiers verifier)
    
    (ok true)
  )
)

;; Toggle registration status (admin function)
(define-public (toggle-registration)
  (let 
    (
      (admin tx-sender)
    )
    ;; Only admin can toggle registration
    (asserts! (is-eq admin (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    ;; Toggle registration status
    (var-set registration-open (not (var-get registration-open)))
    
    (ok (var-get registration-open))
  )
)

;; READ-ONLY FUNCTIONS

;; Get voter information
(define-read-only (get-voter-info (voter-principal principal))
  (map-get? voters voter-principal)
)

;; Check if voter is eligible to vote
(define-read-only (is-voter-eligible (voter-principal principal))
  (match (map-get? voters voter-principal)
    voter-data (get voting-eligibility voter-data)
    false
  )
)

;; Get voter verification status
(define-read-only (get-voter-status (voter-principal principal))
  (match (map-get? voters voter-principal)
    voter-data (get verification-status voter-data)
    "not-registered"
  )
)

;; Get registration statistics
(define-read-only (get-registration-stats)
  {
    total-registered: (var-get total-registered),
    total-verified: (var-get total-verified),
    registration-open: (var-get registration-open),
    verification-fee: (var-get verification-fee)
  }
)

;; Get daily registration count
(define-read-only (get-daily-registrations (day uint))
  (default-to u0 (map-get? daily-registrations day))
)

;; Get monthly registration count
(define-read-only (get-monthly-registrations (month uint))
  (default-to u0 (map-get? monthly-registrations month))
)

;; Check if ID number is already used
(define-read-only (is-id-number-used (id-number (string-ascii 50)))
  (default-to false (map-get? id-numbers-used id-number))
)

;; Check if principal is authorized verifier
(define-read-only (is-authorized-verifier (verifier principal))
  (default-to false (map-get? authorized-verifiers verifier))
)

;; Get verification attempts for a voter
(define-read-only (get-verification-attempts (voter-principal principal))
  (map-get? verification-attempts voter-principal)
)

;; Get contract admin
(define-read-only (get-contract-admin)
  (var-get contract-admin)
)

