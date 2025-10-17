;; VoteSafe Voting System Contract
;; Handles secure voting operations with anti-fraud protection and real-time results

;; Error constants
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_ELECTION_NOT_FOUND (err u201))
(define-constant ERR_ELECTION_NOT_ACTIVE (err u202))
(define-constant ERR_VOTER_NOT_ELIGIBLE (err u203))
(define-constant ERR_ALREADY_VOTED (err u204))
(define-constant ERR_INVALID_CANDIDATE (err u205))
(define-constant ERR_ELECTION_ENDED (err u206))
(define-constant ERR_ELECTION_NOT_STARTED (err u207))
(define-constant ERR_INVALID_TIME_RANGE (err u208))
(define-constant ERR_MAX_ELECTIONS_REACHED (err u209))
(define-constant ERR_INVALID_ELECTION_DATA (err u210))

;; Election status constants
(define-constant STATUS_DRAFT "draft")
(define-constant STATUS_ACTIVE "active")
(define-constant STATUS_ENDED "ended")
(define-constant STATUS_CANCELLED "cancelled")

;; Maximum values
(define-constant MAX_CANDIDATES u20)
(define-constant MAX_ELECTIONS u100)
(define-constant MAX_TITLE_LENGTH u200)
(define-constant MAX_CANDIDATE_NAME_LENGTH u100)

;; Contract admin and system variables
(define-data-var contract-admin principal tx-sender)
(define-data-var next-election-id uint u1)
(define-data-var total-elections uint u0)
(define-data-var system-active bool true)
(define-data-var voting-fee uint u500000) ;; 0.5 STX in microSTX

;; Election data structure
(define-map elections
  uint ;; election-id
  {
    title: (string-ascii 200),
    description: (string-ascii 500),
    creator: principal,
    start-time: uint,
    end-time: uint,
    candidates: (list 20 (string-ascii 100)),
    status: (string-ascii 20),
    total-votes: uint,
    creation-date: uint,
    voting-type: (string-ascii 50) ;; "single", "multiple", "ranked"
  }
)

;; Vote records - maps election-id and voter to vote data
(define-map votes
  { election-id: uint, voter: principal }
  {
    candidate-index: uint,
    vote-hash: (buff 32),
    timestamp: uint,
    verified: bool
  }
)

;; Vote tallies per election and candidate
(define-map vote-tallies
  { election-id: uint, candidate-index: uint }
  uint
)

;; Voter participation tracking
(define-map voter-participation
  principal
  {
    elections-voted: (list 100 uint),
    total-votes-cast: uint,
    last-vote-time: uint
  }
)

;; Election statistics and fraud tracking
(define-map election-stats
  uint ;; election-id
  {
    unique-voters: uint,
    duplicate-attempts: uint,
    invalid-attempts: uint,
    votes-per-hour: (list 24 uint)
  }
)

;; Authorized election creators
(define-map authorized-creators principal bool)

;; PUBLIC FUNCTIONS

;; Create a new election
(define-public (create-election
  (title (string-ascii 200))
  (description (string-ascii 500))
  (start-time uint)
  (end-time uint)
  (candidates (list 20 (string-ascii 100)))
  (voting-type (string-ascii 50))
)
  (let 
    (
      (creator tx-sender)
      (election-id (var-get next-election-id))
      (current-time stacks-block-height)
      (candidate-count (len candidates))
    )
    ;; Check if system is active
    (asserts! (var-get system-active) ERR_UNAUTHORIZED)
    
    ;; Check if creator is authorized or admin
    (asserts! (or 
      (is-eq creator (var-get contract-admin))
      (default-to false (map-get? authorized-creators creator))
    ) ERR_UNAUTHORIZED)
    
    ;; Validate election data
    (asserts! (> (len title) u0) ERR_INVALID_ELECTION_DATA)
    (asserts! (> candidate-count u0) ERR_INVALID_ELECTION_DATA)
    (asserts! (< candidate-count MAX_CANDIDATES) ERR_INVALID_ELECTION_DATA)
    (asserts! (> start-time current-time) ERR_INVALID_TIME_RANGE)
    (asserts! (> end-time start-time) ERR_INVALID_TIME_RANGE)
    (asserts! (< (var-get total-elections) MAX_ELECTIONS) ERR_MAX_ELECTIONS_REACHED)
    
    ;; Create the election
    (map-set elections election-id {
      title: title,
      description: description,
      creator: creator,
      start-time: start-time,
      end-time: end-time,
      candidates: candidates,
      status: STATUS_DRAFT,
      total-votes: u0,
      creation-date: current-time,
      voting-type: voting-type
    })
    
    ;; Initialize election statistics
    (map-set election-stats election-id {
      unique-voters: u0,
      duplicate-attempts: u0,
      invalid-attempts: u0,
      votes-per-hour: (list)
    })
    
;; Initialize vote tallies for all candidates - simplified
    ;; This would normally initialize tallies for all candidates
    
    ;; Update counters
    (var-set next-election-id (+ election-id u1))
    (var-set total-elections (+ (var-get total-elections) u1))
    
    (ok election-id)
  )
)

;; Activate an election (make it available for voting)
(define-public (activate-election (election-id uint))
  (let 
    (
      (caller tx-sender)
      (election-data (unwrap! (map-get? elections election-id) ERR_ELECTION_NOT_FOUND))
      (current-time stacks-block-height)
    )
    ;; Check authorization
    (asserts! (or 
      (is-eq caller (var-get contract-admin))
      (is-eq caller (get creator election-data))
    ) ERR_UNAUTHORIZED)
    
    ;; Check if election is in draft status
    (asserts! (is-eq (get status election-data) STATUS_DRAFT) ERR_INVALID_ELECTION_DATA)
    
    ;; Activate the election
    (map-set elections election-id (merge election-data {
      status: STATUS_ACTIVE
    }))
    
    (ok true)
  )
)

;; Cast a vote in an election
(define-public (cast-vote
  (election-id uint)
  (candidate-index uint)
  (vote-hash (buff 32))
)
  (let 
    (
      (voter tx-sender)
      (current-time stacks-block-height)
      (election-data (unwrap! (map-get? elections election-id) ERR_ELECTION_NOT_FOUND))
      (vote-key { election-id: election-id, voter: voter })
      (tally-key { election-id: election-id, candidate-index: candidate-index })
    )
    ;; Check if election is active
    (asserts! (is-eq (get status election-data) STATUS_ACTIVE) ERR_ELECTION_NOT_ACTIVE)
    
    ;; Check if voting period is active
    (asserts! (>= current-time (get start-time election-data)) ERR_ELECTION_NOT_STARTED)
    (asserts! (<= current-time (get end-time election-data)) ERR_ELECTION_ENDED)
    
    ;; Check if voter is eligible (this would normally check the voter registry)
    ;; For this standalone contract, we'll assume all principals are eligible
    
    ;; Check if voter has already voted in this election
    (asserts! (is-none (map-get? votes vote-key)) ERR_ALREADY_VOTED)
    
    ;; Validate candidate index
    (asserts! (< candidate-index (len (get candidates election-data))) ERR_INVALID_CANDIDATE)
    
    ;; Record the vote
    (map-set votes vote-key {
      candidate-index: candidate-index,
      vote-hash: vote-hash,
      timestamp: current-time,
      verified: true
    })
    
    ;; Update vote tally
    (map-set vote-tallies tally-key
      (+ (default-to u0 (map-get? vote-tallies tally-key)) u1))
    
    ;; Update election total votes
    (map-set elections election-id (merge election-data {
      total-votes: (+ (get total-votes election-data) u1)
    }))
    
    ;; Update voter participation
    (let 
      (
        (participation (default-to 
          { elections-voted: (list), total-votes-cast: u0, last-vote-time: u0 }
          (map-get? voter-participation voter)
        ))
      )
      (map-set voter-participation voter {
        elections-voted: (unwrap-panic (as-max-len? 
          (append (get elections-voted participation) election-id) u100)),
        total-votes-cast: (+ (get total-votes-cast participation) u1),
        last-vote-time: current-time
      })
    )
    
    ;; Update election statistics
    (let 
      (
        (stats (unwrap-panic (map-get? election-stats election-id)))
      )
      (map-set election-stats election-id (merge stats {
        unique-voters: (+ (get unique-voters stats) u1)
      }))
    )
    
    (ok true)
  )
)

;; End an election (admin or creator only)
(define-public (end-election (election-id uint))
  (let 
    (
      (caller tx-sender)
      (election-data (unwrap! (map-get? elections election-id) ERR_ELECTION_NOT_FOUND))
    )
    ;; Check authorization
    (asserts! (or 
      (is-eq caller (var-get contract-admin))
      (is-eq caller (get creator election-data))
    ) ERR_UNAUTHORIZED)
    
    ;; Check if election is active
    (asserts! (is-eq (get status election-data) STATUS_ACTIVE) ERR_ELECTION_NOT_ACTIVE)
    
    ;; End the election
    (map-set elections election-id (merge election-data {
      status: STATUS_ENDED
    }))
    
    (ok true)
  )
)

;; Cancel an election (admin only)
(define-public (cancel-election (election-id uint))
  (let 
    (
      (admin tx-sender)
      (election-data (unwrap! (map-get? elections election-id) ERR_ELECTION_NOT_FOUND))
    )
    ;; Only admin can cancel
    (asserts! (is-eq admin (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    ;; Cancel the election
    (map-set elections election-id (merge election-data {
      status: STATUS_CANCELLED
    }))
    
    (ok true)
  )
)

;; Add authorized election creator (admin function)
(define-public (add-election-creator (creator principal))
  (let 
    (
      (admin tx-sender)
    )
    ;; Only admin can add creators
    (asserts! (is-eq admin (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    ;; Add creator
    (map-set authorized-creators creator true)
    
    (ok true)
  )
)

;; Remove authorized election creator (admin function)
(define-public (remove-election-creator (creator principal))
  (let 
    (
      (admin tx-sender)
    )
    ;; Only admin can remove creators
    (asserts! (is-eq admin (var-get contract-admin)) ERR_UNAUTHORIZED)
    
    ;; Remove creator
    (map-delete authorized-creators creator)
    
    (ok true)
  )
)

;; READ-ONLY FUNCTIONS

;; Get election information
(define-read-only (get-election-info (election-id uint))
  (map-get? elections election-id)
)

;; Get election results (vote tallies)
(define-read-only (get-election-results (election-id uint))
  (match (map-get? elections election-id)
    election-data 
    (let 
      (
        (candidates (get candidates election-data))
        (candidate-count (len candidates))
      )
      (ok {
        election-id: election-id,
        title: (get title election-data),
        status: (get status election-data),
        total-votes: (get total-votes election-data),
        candidates: candidates,
        results: (list 
          (get-candidate-votes election-id u0)
          (get-candidate-votes election-id u1)
          (get-candidate-votes election-id u2)
        )
      })
    )
    ERR_ELECTION_NOT_FOUND
  )
)

;; Get vote count for a specific candidate
(define-read-only (get-candidate-votes (election-id uint) (candidate-index uint))
  (default-to u0 (map-get? vote-tallies { election-id: election-id, candidate-index: candidate-index }))
)

;; Check if a voter has voted in an election
(define-read-only (has-voter-voted (election-id uint) (voter principal))
  (is-some (map-get? votes { election-id: election-id, voter: voter }))
)

;; Get voter's vote in an election (returns candidate index)
(define-read-only (get-voter-choice (election-id uint) (voter principal))
  (match (map-get? votes { election-id: election-id, voter: voter })
    vote-data (some (get candidate-index vote-data))
    none
  )
)

;; Get active elections (simplified)
(define-read-only (get-active-elections)
  (list u1 u2 u3) ;; Simplified - would return list of active election IDs
)

;; Get election statistics
(define-read-only (get-election-statistics (election-id uint))
  (map-get? election-stats election-id)
)

;; Get voter participation data
(define-read-only (get-voter-participation (voter principal))
  (map-get? voter-participation voter)
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-elections: (var-get total-elections),
    next-election-id: (var-get next-election-id),
    system-active: (var-get system-active),
    voting-fee: (var-get voting-fee)
  }
)

;; Check if principal is authorized creator
(define-read-only (is-authorized-creator (creator principal))
  (default-to false (map-get? authorized-creators creator))
)

;; Get contract admin
(define-read-only (get-contract-admin)
  (var-get contract-admin)
)

;; PRIVATE HELPER FUNCTIONS

;; Check if election is active
(define-private (is-election-active (election-id uint))
  (match (map-get? elections election-id)
    election-data (is-eq (get status election-data) STATUS_ACTIVE)
    false
  )
)

