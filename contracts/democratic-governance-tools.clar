;; Cooperative Economy Platform - Democratic Governance Tools
;; Blockchain-based voting and decision-making systems for cooperatives

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-parameters (err u104))
(define-constant err-voting-closed (err u105))
(define-constant err-already-voted (err u106))
(define-constant err-insufficient-quorum (err u107))
(define-constant err-proposal-expired (err u108))

;; Data structures
(define-map cooperatives
    principal
    {
        name: (string-ascii 100),
        description: (string-ascii 500),
        member-count: uint,
        admin: principal,
        created-at: uint,
        is-active: bool,
        governance-type: uint, ;; 1=simple-majority, 2=supermajority, 3=quadratic
        quorum-threshold: uint ;; percentage required for quorum
    }
)

(define-map cooperative-members
    { cooperative: principal, member: principal }
    {
        joined-at: uint,
        voting-power: uint,
        is-active: bool,
        role: uint, ;; 1=member, 2=delegate, 3=admin
        reputation-score: uint
    }
)

(define-map proposals
    uint
    {
        cooperative: principal,
        proposer: principal,
        title: (string-ascii 200),
        description: (string-ascii 1000),
        proposal-type: uint, ;; 1=policy, 2=funding, 3=membership, 4=governance
        created-at: uint,
        voting-start: uint,
        voting-end: uint,
        status: uint, ;; 1=draft, 2=voting, 3=passed, 4=rejected, 5=expired
        yes-votes: uint,
        no-votes: uint,
        abstain-votes: uint,
        total-voting-power: uint,
        execution-data: (optional (string-ascii 500))
    }
)

(define-map votes
    { proposal-id: uint, voter: principal }
    {
        vote: uint, ;; 1=yes, 2=no, 3=abstain
        voting-power: uint,
        timestamp: uint,
        delegation-source: (optional principal)
    }
)

(define-map delegations
    { delegator: principal, cooperative: principal }
    {
        delegate: principal,
        voting-power: uint,
        created-at: uint,
        is-active: bool
    }
)

(define-map governance-settings
    principal
    {
        voting-period: uint, ;; in blocks
        proposal-deposit: uint, ;; STX required to create proposal
        execution-delay: uint, ;; blocks to wait before execution
        min-participation: uint, ;; minimum participation percentage
        supermajority-threshold: uint ;; percentage for supermajority decisions
    }
)

;; Storage variables
(define-data-var next-proposal-id uint u1)
(define-data-var platform-fee uint u1000000) ;; 1 STX in microSTX

;; Public functions

;; Register a new cooperative
(define-public (register-cooperative
    (name (string-ascii 100))
    (description (string-ascii 500))
    (governance-type uint)
    (quorum-threshold uint)
)
    (let (
        (cooperative tx-sender)
        (current-time u1)
    )
        (asserts! (is-none (map-get? cooperatives cooperative)) err-already-exists)
        (asserts! (<= governance-type u3) err-invalid-parameters)
        (asserts! (and (>= quorum-threshold u1) (<= quorum-threshold u100)) err-invalid-parameters)
        
        ;; Pay platform fee
        (try! (stx-transfer? (var-get platform-fee) cooperative contract-owner))
        
        (map-set cooperatives cooperative {
            name: name,
            description: description,
            member-count: u1,
            admin: cooperative,
            created-at: current-time,
            is-active: true,
            governance-type: governance-type,
            quorum-threshold: quorum-threshold
        })
        
        ;; Register admin as first member
        (map-set cooperative-members { cooperative: cooperative, member: cooperative } {
            joined-at: current-time,
            voting-power: u100,
            is-active: true,
            role: u3,
            reputation-score: u100
        })
        
        ;; Set default governance settings
        (map-set governance-settings cooperative {
            voting-period: u144, ;; 1 day in blocks
            proposal-deposit: u100000, ;; 0.1 STX
            execution-delay: u144,
            min-participation: u20, ;; 20%
            supermajority-threshold: u67 ;; 67%
        })
        
        (ok cooperative)
    )
)

;; Add member to cooperative
(define-public (add-member
    (cooperative principal)
    (new-member principal)
    (voting-power uint)
    (role uint)
)
    (let (
        (coop-data (unwrap! (map-get? cooperatives cooperative) err-not-found))
        (admin-member (unwrap! (map-get? cooperative-members { cooperative: cooperative, member: tx-sender }) err-unauthorized))
        (current-time u1)
    )
        (asserts! (get is-active coop-data) err-not-found)
        (asserts! (>= (get role admin-member) u3) err-unauthorized)
        (asserts! (is-none (map-get? cooperative-members { cooperative: cooperative, member: new-member })) err-already-exists)
        (asserts! (and (>= role u1) (<= role u2)) err-invalid-parameters)
        (asserts! (> voting-power u0) err-invalid-parameters)
        
        (map-set cooperative-members { cooperative: cooperative, member: new-member } {
            joined-at: current-time,
            voting-power: voting-power,
            is-active: true,
            role: role,
            reputation-score: u50
        })
        
        ;; Update member count
        (map-set cooperatives cooperative 
            (merge coop-data { member-count: (+ (get member-count coop-data) u1) })
        )
        
        (ok true)
    )
)

;; Create a new proposal
(define-public (create-proposal
    (cooperative principal)
    (title (string-ascii 200))
    (description (string-ascii 1000))
    (proposal-type uint)
    (voting-duration uint)
    (execution-data (optional (string-ascii 500)))
)
    (let (
        (proposer tx-sender)
        (proposal-id (var-get next-proposal-id))
        (current-time u1)
        (coop-data (unwrap! (map-get? cooperatives cooperative) err-not-found))
        (member-data (unwrap! (map-get? cooperative-members { cooperative: cooperative, member: proposer }) err-unauthorized))
        (settings (unwrap! (map-get? governance-settings cooperative) err-not-found))
        (voting-start (+ current-time u1))
        (voting-end (+ voting-start voting-duration))
    )
        (asserts! (get is-active coop-data) err-not-found)
        (asserts! (get is-active member-data) err-unauthorized)
        (asserts! (<= proposal-type u4) err-invalid-parameters)
        (asserts! (> voting-duration u0) err-invalid-parameters)
        
        ;; Pay proposal deposit
        (try! (stx-transfer? (get proposal-deposit settings) proposer (as-contract tx-sender)))
        
        (map-set proposals proposal-id {
            cooperative: cooperative,
            proposer: proposer,
            title: title,
            description: description,
            proposal-type: proposal-type,
            created-at: current-time,
            voting-start: voting-start,
            voting-end: voting-end,
            status: u2, ;; voting
            yes-votes: u0,
            no-votes: u0,
            abstain-votes: u0,
            total-voting-power: u0,
            execution-data: execution-data
        })
        
        (var-set next-proposal-id (+ proposal-id u1))
        (ok proposal-id)
    )
)

;; Cast a vote on proposal
(define-public (vote-on-proposal
    (proposal-id uint)
    (vote uint) ;; 1=yes, 2=no, 3=abstain
)
    (let (
        (voter tx-sender)
        (current-time u1)
        (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
        (member-data (unwrap! (map-get? cooperative-members { cooperative: (get cooperative proposal), member: voter }) err-unauthorized))
        (voting-power (get voting-power member-data))
    )
        (asserts! (is-eq (get status proposal) u2) err-voting-closed)
        (asserts! (>= current-time (get voting-start proposal)) err-voting-closed)
        (asserts! (< current-time (get voting-end proposal)) err-voting-closed)
        (asserts! (get is-active member-data) err-unauthorized)
        (asserts! (and (>= vote u1) (<= vote u3)) err-invalid-parameters)
        (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: voter })) err-already-voted)
        
        ;; Record vote
        (map-set votes { proposal-id: proposal-id, voter: voter } {
            vote: vote,
            voting-power: voting-power,
            timestamp: current-time,
            delegation-source: none
        })
        
        ;; Update proposal vote counts
        (let (
            (updated-proposal (merge proposal {
                yes-votes: (if (is-eq vote u1) (+ (get yes-votes proposal) voting-power) (get yes-votes proposal)),
                no-votes: (if (is-eq vote u2) (+ (get no-votes proposal) voting-power) (get no-votes proposal)),
                abstain-votes: (if (is-eq vote u3) (+ (get abstain-votes proposal) voting-power) (get abstain-votes proposal)),
                total-voting-power: (+ (get total-voting-power proposal) voting-power)
            }))
        )
            (map-set proposals proposal-id updated-proposal)
        )
        
        (ok true)
    )
)

;; Finalize proposal (check results and update status)
(define-public (finalize-proposal (proposal-id uint))
    (let (
        (proposal (unwrap! (map-get? proposals proposal-id) err-not-found))
        (cooperative (get cooperative proposal))
        (coop-data (unwrap! (map-get? cooperatives cooperative) err-not-found))
        (settings (unwrap! (map-get? governance-settings cooperative) err-not-found))
        (current-time u1)
        (total-members (get member-count coop-data))
        (participation-rate (/ (* (get total-voting-power proposal) u100) (* total-members u100)))
        (quorum-met (>= participation-rate (get quorum-threshold coop-data)))
    )
        (asserts! (is-eq (get status proposal) u2) err-voting-closed)
        (asserts! (>= current-time (get voting-end proposal)) err-voting-closed)
        
        (let (
            (new-status 
                (if quorum-met
                    (if (> (get yes-votes proposal) (get no-votes proposal))
                        (if (is-eq (get governance-type coop-data) u2)
                            ;; Supermajority check
                            (if (>= (/ (* (get yes-votes proposal) u100) (get total-voting-power proposal)) (get supermajority-threshold settings))
                                u3 ;; passed
                                u4 ;; rejected
                            )
                            u3 ;; passed (simple majority)
                        )
                        u4 ;; rejected
                    )
                    u4 ;; rejected due to insufficient quorum
                )
            )
        )
            (map-set proposals proposal-id (merge proposal { status: new-status }))
            (ok new-status)
        )
    )
)

;; Delegate voting power
(define-public (delegate-voting-power
    (cooperative principal)
    (delegate principal)
)
    (let (
        (delegator tx-sender)
        (current-time u1)
        (delegator-member (unwrap! (map-get? cooperative-members { cooperative: cooperative, member: delegator }) err-unauthorized))
        (delegate-member (unwrap! (map-get? cooperative-members { cooperative: cooperative, member: delegate }) err-not-found))
    )
        (asserts! (get is-active delegator-member) err-unauthorized)
        (asserts! (get is-active delegate-member) err-not-found)
        (asserts! (not (is-eq delegator delegate)) err-invalid-parameters)
        
        (map-set delegations { delegator: delegator, cooperative: cooperative } {
            delegate: delegate,
            voting-power: (get voting-power delegator-member),
            created-at: current-time,
            is-active: true
        })
        
        (ok true)
    )
)

;; Update governance settings (admin only)
(define-public (update-governance-settings
    (cooperative principal)
    (voting-period uint)
    (proposal-deposit uint)
    (execution-delay uint)
    (min-participation uint)
    (supermajority-threshold uint)
)
    (let (
        (admin-member (unwrap! (map-get? cooperative-members { cooperative: cooperative, member: tx-sender }) err-unauthorized))
    )
        (asserts! (>= (get role admin-member) u3) err-unauthorized)
        (asserts! (and (>= min-participation u1) (<= min-participation u100)) err-invalid-parameters)
        (asserts! (and (>= supermajority-threshold u51) (<= supermajority-threshold u100)) err-invalid-parameters)
        
        (map-set governance-settings cooperative {
            voting-period: voting-period,
            proposal-deposit: proposal-deposit,
            execution-delay: execution-delay,
            min-participation: min-participation,
            supermajority-threshold: supermajority-threshold
        })
        
        (ok true)
    )
)

;; Read-only functions

;; Get cooperative information
(define-read-only (get-cooperative (cooperative principal))
    (map-get? cooperatives cooperative)
)

;; Get member information
(define-read-only (get-member (cooperative principal) (member principal))
    (map-get? cooperative-members { cooperative: cooperative, member: member })
)

;; Get proposal information
(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

;; Get vote information
(define-read-only (get-vote (proposal-id uint) (voter principal))
    (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Get delegation information
(define-read-only (get-delegation (delegator principal) (cooperative principal))
    (map-get? delegations { delegator: delegator, cooperative: cooperative })
)

;; Get governance settings
(define-read-only (get-governance-settings (cooperative principal))
    (map-get? governance-settings cooperative)
)

;; Check if member can vote
(define-read-only (can-member-vote (cooperative principal) (member principal))
    (match (map-get? cooperative-members { cooperative: cooperative, member: member })
        member-data (get is-active member-data)
        false
    )
)

;; Calculate proposal results
(define-read-only (get-proposal-results (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal (some {
            yes-votes: (get yes-votes proposal),
            no-votes: (get no-votes proposal),
            abstain-votes: (get abstain-votes proposal),
            total-voting-power: (get total-voting-power proposal),
            status: (get status proposal)
        })
        none
    )
)

;; Administrative functions

;; Update platform fee (owner only)
(define-public (update-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set platform-fee new-fee)
        (ok true)
    )
)

;; title: democratic-governance-tools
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

