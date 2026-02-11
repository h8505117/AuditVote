;; AuditVote - Blockchain Election Audit System
;; A comprehensive smart contract for transparent and immutable election auditing

;; =============================================================================
;; CONSTANTS AND ERROR CODES
;; =============================================================================

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ELECTION-NOT-FOUND (err u101))
(define-constant ERR-CANDIDATE-NOT-FOUND (err u102))
(define-constant ERR-ELECTION-INACTIVE (err u103))
(define-constant ERR-ALREADY-VOTED (err u104))
(define-constant ERR-VOTING-PERIOD-ENDED (err u105))
(define-constant ERR-INVALID-ELECTION-ID (err u106))
(define-constant ERR-INVALID-CANDIDATE-ID (err u107))
(define-constant ERR-ELECTION-ALREADY-EXISTS (err u108))
(define-constant ERR-CANDIDATE-ALREADY-REGISTERED (err u109))
(define-constant ERR-EMPTY-ELECTION-TITLE (err u110))
(define-constant ERR-EMPTY-CANDIDATE-NAME (err u111))
(define-constant ERR-ZERO-VOTING-PERIOD (err u112))

;; Maximum values for validation
(define-constant MAX-ELECTION-TITLE-LENGTH u128)
(define-constant MAX-CANDIDATE-NAME-LENGTH u64)
(define-constant MIN-VOTING-PERIOD u100) ;; Minimum 100 blocks

;; =============================================================================
;; DATA STRUCTURES
;; =============================================================================

;; Election data structure
(define-map elections
    uint ;; election-id
    {
        title: (string-ascii 128),
        creator: principal,
        start-height: uint,
        end-height: uint,
        is-active: bool,
        total-votes: uint,
        created-at: uint
    }
)

;; Candidate data structure
(define-map candidates
    { election-id: uint, candidate-id: uint }
    {
        name: (string-ascii 64),
        vote-count: uint,
        registered-by: principal,
        registered-at: uint
    }
)

;; Vote records for immutable audit trail
(define-map votes
    { election-id: uint, voter: principal }
    {
        candidate-id: uint,
        vote-height: uint,
        vote-hash: (buff 32)
    }
)

;; Audit log for all significant events
(define-map audit-log
    uint ;; log-id
    {
        event-type: (string-ascii 32),
        election-id: uint,
        principal-involved: principal,
        block-height: uint,
        details: (string-ascii 128)
    }
)

;; Voter eligibility tracking
(define-map voter-eligibility
    { election-id: uint, voter: principal }
    bool
)

;; =============================================================================
;; DATA VARIABLES
;; =============================================================================

(define-data-var election-counter uint u0)
(define-data-var candidate-counter uint u0)
(define-data-var audit-log-counter uint u0)

;; Administrator list
(define-data-var admin-list (list 10 principal) (list CONTRACT-OWNER))

;; =============================================================================
;; PRIVATE FUNCTIONS
;; =============================================================================

;; Check if caller is authorized administrator
(define-private (is-admin (user principal))
    (is-some (index-of (var-get admin-list) user))
)

;; Generate vote hash for integrity verification
(define-private (generate-vote-hash (election-id uint) (candidate-id uint) (voter principal))
    (hash160 (concat 
        (concat (unwrap-panic (to-consensus-buff? election-id)) 
               (unwrap-panic (to-consensus-buff? candidate-id)))
        (unwrap-panic (to-consensus-buff? voter))
    ))
)

;; Validate election title
(define-private (is-valid-election-title (title (string-ascii 128)))
    (and 
        (> (len title) u0)
        (<= (len title) MAX-ELECTION-TITLE-LENGTH)
    )
)

;; Validate candidate name
(define-private (is-valid-candidate-name (name (string-ascii 64)))
    (and 
        (> (len name) u0)
        (<= (len name) MAX-CANDIDATE-NAME-LENGTH)
    )
)

;; Log audit event
(define-private (log-audit-event (event-type (string-ascii 32)) (election-id uint) (details (string-ascii 128)))
    (let
        ((log-id (+ (var-get audit-log-counter) u1)))
        (var-set audit-log-counter log-id)
        (map-set audit-log log-id {
            event-type: event-type,
            election-id: election-id,
            principal-involved: tx-sender,
            block-height: stacks-block-height,
            details: details
        })
        (ok log-id)
    )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - ELECTION MANAGEMENT
;; =============================================================================

;; Create a new election
(define-public (create-election (title (string-ascii 128)) (voting-period uint))
    (let
        ((election-id (+ (var-get election-counter) u1))
         (start-height stacks-block-height)
         (end-height (+ stacks-block-height voting-period)))
        
        ;; Validate inputs
        (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-election-title title) ERR-EMPTY-ELECTION-TITLE)
        (asserts! (>= voting-period MIN-VOTING-PERIOD) ERR-ZERO-VOTING-PERIOD)
        
        ;; Check if election already exists (prevent duplicate titles)
        (asserts! (is-none (map-get? elections election-id)) ERR-ELECTION-ALREADY-EXISTS)
        
        ;; Create election
        (map-set elections election-id {
            title: title,
            creator: tx-sender,
            start-height: start-height,
            end-height: end-height,
            is-active: true,
            total-votes: u0,
            created-at: stacks-block-height
        })
        
        ;; Update counter
        (var-set election-counter election-id)
        
        ;; Log audit event
        (unwrap-panic (log-audit-event "ELECTION_CREATED" election-id title))
        
        (ok election-id)
    )
)

;; Register a candidate for an election
(define-public (register-candidate (election-id uint) (candidate-name (string-ascii 64)))
    (let
        ((candidate-id (+ (var-get candidate-counter) u1))
         (election (unwrap! (map-get? elections election-id) ERR-ELECTION-NOT-FOUND)))
        
        ;; Validate inputs
        (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-valid-candidate-name candidate-name) ERR-EMPTY-CANDIDATE-NAME)
        (asserts! (get is-active election) ERR-ELECTION-INACTIVE)
        (asserts! (< stacks-block-height (get end-height election)) ERR-VOTING-PERIOD-ENDED)
        
        ;; Check if candidate already registered for this election
        (asserts! (is-none (map-get? candidates { election-id: election-id, candidate-id: candidate-id }))
                 ERR-CANDIDATE-ALREADY-REGISTERED)
        
        ;; Register candidate
        (map-set candidates { election-id: election-id, candidate-id: candidate-id } {
            name: candidate-name,
            vote-count: u0,
            registered-by: tx-sender,
            registered-at: stacks-block-height
        })
        
        ;; Update counter
        (var-set candidate-counter candidate-id)
        
        ;; Log audit event
        (unwrap-panic (log-audit-event "CANDIDATE_REGISTERED" election-id candidate-name))
        
        (ok candidate-id)
    )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - VOTING
;; =============================================================================

;; Cast a vote
(define-public (cast-vote (election-id uint) (candidate-id uint))
    (let
        ((election (unwrap! (map-get? elections election-id) ERR-ELECTION-NOT-FOUND))
         (candidate (unwrap! (map-get? candidates { election-id: election-id, candidate-id: candidate-id }) 
                            ERR-CANDIDATE-NOT-FOUND))
         (vote-hash (generate-vote-hash election-id candidate-id tx-sender)))
        
        ;; Validate voting conditions
        (asserts! (get is-active election) ERR-ELECTION-INACTIVE)
        (asserts! (< stacks-block-height (get end-height election)) ERR-VOTING-PERIOD-ENDED)
        (asserts! (is-none (map-get? votes { election-id: election-id, voter: tx-sender })) ERR-ALREADY-VOTED)
        
        ;; Record the vote
        (map-set votes { election-id: election-id, voter: tx-sender } {
            candidate-id: candidate-id,
            vote-height: stacks-block-height,
            vote-hash: vote-hash
        })
        
        ;; Update candidate vote count
        (map-set candidates { election-id: election-id, candidate-id: candidate-id }
                (merge candidate { vote-count: (+ (get vote-count candidate) u1) }))
        
        ;; Update election total votes
        (map-set elections election-id
                (merge election { total-votes: (+ (get total-votes election) u1) }))
        
        ;; Log audit event
        (unwrap-panic (log-audit-event "VOTE_CAST" election-id "Vote recorded successfully"))
        
        (ok true)
    )
)

;; Close an election
(define-public (close-election (election-id uint))
    (let
        ((election (unwrap! (map-get? elections election-id) ERR-ELECTION-NOT-FOUND)))
        
        ;; Validate authorization
        (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (get is-active election) ERR-ELECTION-INACTIVE)
        
        ;; Close election
        (map-set elections election-id
                (merge election { is-active: false }))
        
        ;; Log audit event
        (unwrap-panic (log-audit-event "ELECTION_CLOSED" election-id "Election closed by administrator"))
        
        (ok true)
    )
)

;; Add admin to the system
(define-public (add-admin (new-admin principal))
    (let
        ((current-admins (var-get admin-list)))
        
        ;; Only existing admin can add new admin
        (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
        
        ;; Add new admin to list
        (var-set admin-list (unwrap-panic (as-max-len? (append current-admins new-admin) u10)))
        
        ;; Log audit event
        (unwrap-panic (log-audit-event "ADMIN_ADDED" u0 "New administrator added to system"))
        
        (ok true)
    )
)

;; =============================================================================
;; READ-ONLY FUNCTIONS - DATA RETRIEVAL
;; =============================================================================

;; Get election details
(define-read-only (get-election-info (election-id uint))
    (map-get? elections election-id)
)

;; Get candidate information
(define-read-only (get-candidate-info (election-id uint) (candidate-id uint))
    (map-get? candidates { election-id: election-id, candidate-id: candidate-id })
)

;; Get vote record (for audit purposes)
(define-read-only (get-vote-record (election-id uint) (voter principal))
    (map-get? votes { election-id: election-id, voter: voter })
)

;; Get election results
(define-read-only (get-election-results (election-id uint))
    (let
        ((election (unwrap! (map-get? elections election-id) ERR-ELECTION-NOT-FOUND)))
        (ok {
            election-id: election-id,
            title: (get title election),
            total-votes: (get total-votes election),
            is-active: (get is-active election),
            start-height: (get start-height election),
            end-height: (get end-height election)
        })
    )
)

;; Check if voter has voted
(define-read-only (has-voted (election-id uint) (voter principal))
    (is-some (map-get? votes { election-id: election-id, voter: voter }))
)

;; Get current election counter
(define-read-only (get-election-counter)
    (var-get election-counter)
)

;; Get current candidate counter
(define-read-only (get-candidate-counter)
    (var-get candidate-counter)
)

;; Get audit log entry
(define-read-only (get-audit-log-entry (log-id uint))
    (map-get? audit-log log-id)
)

;; Check if user is admin
(define-read-only (is-user-admin (user principal))
    (is-admin user)
)

;; Verify vote integrity
(define-read-only (verify-vote-integrity (election-id uint) (candidate-id uint) (voter principal))
    (let
        ((vote-record (map-get? votes { election-id: election-id, voter: voter }))
         (expected-hash (generate-vote-hash election-id candidate-id voter)))
        (match vote-record
            vote-data (ok (is-eq (get vote-hash vote-data) expected-hash))
            (err ERR-ELECTION-NOT-FOUND)
        )
    )
)

;; Get total number of audit log entries
(define-read-only (get-audit-log-count)
    (var-get audit-log-counter)
)

;; Check if election is active and within voting period
(define-read-only (is-election-votable (election-id uint))
    (match (map-get? elections election-id)
        election (and 
                   (get is-active election)
                   (< stacks-block-height (get end-height election))
                 )
        false
    )
)

;; Get election status summary
(define-read-only (get-election-status (election-id uint))
    (match (map-get? elections election-id)
        election (ok {
                    exists: true,
                    is-active: (get is-active election),
                    is-votable: (and 
                                  (get is-active election)
                                  (< stacks-block-height (get end-height election))
                                ),
                    blocks-remaining: (if (< stacks-block-height (get end-height election))
                                        (- (get end-height election) stacks-block-height)
                                        u0
                                      )
                  })
        (ok { exists: false, is-active: false, is-votable: false, blocks-remaining: u0 })
    )
)

