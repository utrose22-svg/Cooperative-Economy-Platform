;; Cooperative Economy Platform - Resource Sharing Protocols
;; Peer-to-peer platforms for community resource allocation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-already-exists (err u203))
(define-constant err-invalid-parameters (err u204))
(define-constant err-resource-unavailable (err u205))
(define-constant err-booking-conflict (err u206))
(define-constant err-insufficient-payment (err u207))
(define-constant err-reservation-expired (err u208))

;; Data structures
(define-map communities
    principal
    {
        name: (string-ascii 100),
        description: (string-ascii 500),
        admin: principal,
        member-count: uint,
        created-at: uint,
        is-active: bool,
        resource-count: uint,
        sharing-model: uint ;; 1=free, 2=time-based, 3=contribution-based
    }
)

(define-map community-members
    { community: principal, member: principal }
    {
        joined-at: uint,
        reputation-score: uint,
        contribution-points: uint,
        is-active: bool,
        member-type: uint ;; 1=basic, 2=contributor, 3=steward, 4=admin
    }
)

(define-map resources
    uint
    {
        community: principal,
        owner: principal,
        name: (string-ascii 100),
        description: (string-ascii 500),
        category: uint, ;; 1=tools, 2=space, 3=skills, 4=transport, 5=other
        availability-type: uint, ;; 1=always, 2=scheduled, 3=on-request
        location: (string-ascii 200),
        condition: uint, ;; 1=excellent, 2=good, 3=fair, 4=needs-repair
        usage-cost: uint, ;; STX per hour or contribution points
        deposit-required: uint, ;; security deposit in STX
        max-booking-duration: uint, ;; maximum hours per booking
        is-available: bool,
        created-at: uint,
        total-bookings: uint
    }
)

(define-map bookings
    uint
    {
        resource-id: uint,
        borrower: principal,
        start-time: uint,
        end-time: uint,
        total-cost: uint,
        deposit-paid: uint,
        status: uint, ;; 1=pending, 2=active, 3=completed, 4=cancelled, 5=disputed
        booking-type: uint, ;; 1=regular, 2=recurring, 3=emergency
        created-at: uint,
        notes: (optional (string-ascii 300))
    }
)

(define-map resource-schedules
    uint
    {
        resource-id: uint,
        day-of-week: uint, ;; 0=sunday, 1=monday, etc.
        start-hour: uint,
        end-hour: uint,
        is-available: bool
    }
)

(define-map resource-reviews
    { resource-id: uint, reviewer: principal }
    {
        rating: uint, ;; 1-5 stars
        review-text: (string-ascii 500),
        created-at: uint,
        booking-id: uint
    }
)

(define-map maintenance-requests
    uint
    {
        resource-id: uint,
        requester: principal,
        issue-description: (string-ascii 500),
        priority: uint, ;; 1=low, 2=medium, 3=high, 4=urgent
        status: uint, ;; 1=reported, 2=in-progress, 3=completed, 4=deferred
        estimated-cost: uint,
        assigned-to: (optional principal),
        created-at: uint,
        resolved-at: (optional uint)
    }
)

(define-map skill-offerings
    uint
    {
        provider: principal,
        community: principal,
        skill-name: (string-ascii 100),
        description: (string-ascii 500),
        experience-level: uint, ;; 1=beginner, 2=intermediate, 3=advanced, 4=expert
        hourly-rate: uint, ;; in contribution points or STX
        availability: (string-ascii 200),
        is-available: bool,
        total-sessions: uint,
        average-rating: uint,
        created-at: uint
    }
)

(define-map mutual-aid-requests
    uint
    {
        requester: principal,
        community: principal,
        request-type: uint, ;; 1=material, 2=service, 3=financial, 4=emotional
        title: (string-ascii 100),
        description: (string-ascii 500),
        urgency: uint, ;; 1=low, 2=medium, 3=high, 4=emergency
        estimated-value: uint,
        status: uint, ;; 1=open, 2=in-progress, 3=fulfilled, 4=cancelled
        created-at: uint,
        fulfilled-by: (optional principal),
        fulfilled-at: (optional uint)
    }
)

;; Storage variables
(define-data-var next-resource-id uint u1)
(define-data-var next-booking-id uint u1)
(define-data-var next-schedule-id uint u1)
(define-data-var next-maintenance-id uint u1)
(define-data-var next-skill-id uint u1)
(define-data-var next-aid-request-id uint u1)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% in basis points

;; Public functions

;; Register a new community
(define-public (register-community
    (name (string-ascii 100))
    (description (string-ascii 500))
    (sharing-model uint)
)
    (let (
        (community tx-sender)
        (current-time u1)
    )
        (asserts! (is-none (map-get? communities community)) err-already-exists)
        (asserts! (<= sharing-model u3) err-invalid-parameters)
        
        (map-set communities community {
            name: name,
            description: description,
            admin: community,
            member-count: u1,
            created-at: current-time,
            is-active: true,
            resource-count: u0,
            sharing-model: sharing-model
        })
        
        ;; Register admin as first member
        (map-set community-members { community: community, member: community } {
            joined-at: current-time,
            reputation-score: u100,
            contribution-points: u1000,
            is-active: true,
            member-type: u4
        })
        
        (ok community)
    )
)

;; Join a community
(define-public (join-community (community principal))
    (let (
        (new-member tx-sender)
        (current-time u1)
        (community-data (unwrap! (map-get? communities community) err-not-found))
    )
        (asserts! (get is-active community-data) err-not-found)
        (asserts! (is-none (map-get? community-members { community: community, member: new-member })) err-already-exists)
        
        (map-set community-members { community: community, member: new-member } {
            joined-at: current-time,
            reputation-score: u50,
            contribution-points: u100,
            is-active: true,
            member-type: u1
        })
        
        ;; Update member count
        (map-set communities community 
            (merge community-data { member-count: (+ (get member-count community-data) u1) })
        )
        
        (ok true)
    )
)

;; Register a new resource
(define-public (register-resource
    (community principal)
    (name (string-ascii 100))
    (description (string-ascii 500))
    (category uint)
    (availability-type uint)
    (location (string-ascii 200))
    (condition uint)
    (usage-cost uint)
    (deposit-required uint)
    (max-booking-duration uint)
)
    (let (
        (resource-owner tx-sender)
        (resource-id (var-get next-resource-id))
        (current-time u1)
        (community-data (unwrap! (map-get? communities community) err-not-found))
        (member-data (unwrap! (map-get? community-members { community: community, member: resource-owner }) err-unauthorized))
    )
        (asserts! (get is-active community-data) err-not-found)
        (asserts! (get is-active member-data) err-unauthorized)
        (asserts! (<= category u5) err-invalid-parameters)
        (asserts! (<= availability-type u3) err-invalid-parameters)
        (asserts! (<= condition u4) err-invalid-parameters)
        (asserts! (> max-booking-duration u0) err-invalid-parameters)
        
        (map-set resources resource-id {
            community: community,
            owner: resource-owner,
            name: name,
            description: description,
            category: category,
            availability-type: availability-type,
            location: location,
            condition: condition,
            usage-cost: usage-cost,
            deposit-required: deposit-required,
            max-booking-duration: max-booking-duration,
            is-available: true,
            created-at: current-time,
            total-bookings: u0
        })
        
        ;; Update community resource count
        (map-set communities community 
            (merge community-data { resource-count: (+ (get resource-count community-data) u1) })
        )
        
        (var-set next-resource-id (+ resource-id u1))
        (ok resource-id)
    )
)

;; Book a resource
(define-public (book-resource
    (resource-id uint)
    (start-time uint)
    (end-time uint)
    (booking-type uint)
    (notes (optional (string-ascii 300)))
)
    (let (
        (borrower tx-sender)
        (booking-id (var-get next-booking-id))
        (current-time u1)
        (resource (unwrap! (map-get? resources resource-id) err-not-found))
        (member-data (unwrap! (map-get? community-members { community: (get community resource), member: borrower }) err-unauthorized))
        (duration (- end-time start-time))
        (total-cost (* duration (get usage-cost resource)))
        (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u10000))
        (total-payment (+ total-cost platform-fee (get deposit-required resource)))
    )
        (asserts! (get is-available resource) err-resource-unavailable)
        (asserts! (get is-active member-data) err-unauthorized)
        (asserts! (> end-time start-time) err-invalid-parameters)
        (asserts! (<= duration (get max-booking-duration resource)) err-invalid-parameters)
        (asserts! (<= booking-type u3) err-invalid-parameters)
        
        ;; Check for booking conflicts (simplified)
        (asserts! (is-resource-available resource-id start-time end-time) err-booking-conflict)
        
        ;; Process payment
        (try! (stx-transfer? total-payment borrower (as-contract tx-sender)))
        
        (map-set bookings booking-id {
            resource-id: resource-id,
            borrower: borrower,
            start-time: start-time,
            end-time: end-time,
            total-cost: total-cost,
            deposit-paid: (get deposit-required resource),
            status: u1, ;; pending
            booking-type: booking-type,
            created-at: current-time,
            notes: notes
        })
        
        ;; Update resource booking count
        (map-set resources resource-id 
            (merge resource { total-bookings: (+ (get total-bookings resource) u1) })
        )
        
        (var-set next-booking-id (+ booking-id u1))
        (ok booking-id)
    )
)

;; Complete a booking
(define-public (complete-booking (booking-id uint))
    (let (
        (booking (unwrap! (map-get? bookings booking-id) err-not-found))
        (resource (unwrap! (map-get? resources (get resource-id booking)) err-not-found))
        (current-time u1)
    )
        (asserts! (or (is-eq tx-sender (get borrower booking))
                     (is-eq tx-sender (get owner resource))) err-unauthorized)
        (asserts! (is-eq (get status booking) u2) err-invalid-parameters) ;; must be active
        (asserts! (>= current-time (get end-time booking)) err-invalid-parameters)
        
        ;; Return deposit to borrower
        (try! (as-contract (stx-transfer? (get deposit-paid booking) tx-sender (get borrower booking))))
        
        ;; Update booking status
        (map-set bookings booking-id (merge booking { status: u3 })) ;; completed
        
        ;; Update member contribution points
        (let (
            (member-data (unwrap! (map-get? community-members { community: (get community resource), member: (get borrower booking) }) err-not-found))
        )
            (map-set community-members { community: (get community resource), member: (get borrower booking) }
                (merge member-data { contribution-points: (+ (get contribution-points member-data) u10) })
            )
        )
        
        (ok true)
    )
)

;; Submit a maintenance request
(define-public (report-maintenance-issue
    (resource-id uint)
    (issue-description (string-ascii 500))
    (priority uint)
    (estimated-cost uint)
)
    (let (
        (requester tx-sender)
        (maintenance-id (var-get next-maintenance-id))
        (current-time u1)
        (resource (unwrap! (map-get? resources resource-id) err-not-found))
        (member-data (unwrap! (map-get? community-members { community: (get community resource), member: requester }) err-unauthorized))
    )
        (asserts! (get is-active member-data) err-unauthorized)
        (asserts! (<= priority u4) err-invalid-parameters)
        
        (map-set maintenance-requests maintenance-id {
            resource-id: resource-id,
            requester: requester,
            issue-description: issue-description,
            priority: priority,
            status: u1, ;; reported
            estimated-cost: estimated-cost,
            assigned-to: none,
            created-at: current-time,
            resolved-at: none
        })
        
        ;; Mark resource as needs maintenance if high priority
        (if (>= priority u3)
            (map-set resources resource-id (merge resource { is-available: false }))
            true
        )
        
        (var-set next-maintenance-id (+ maintenance-id u1))
        (ok maintenance-id)
    )
)

;; Offer a skill to the community
(define-public (offer-skill
    (community principal)
    (skill-name (string-ascii 100))
    (description (string-ascii 500))
    (experience-level uint)
    (hourly-rate uint)
    (availability (string-ascii 200))
)
    (let (
        (provider tx-sender)
        (skill-id (var-get next-skill-id))
        (current-time u1)
        (member-data (unwrap! (map-get? community-members { community: community, member: provider }) err-unauthorized))
    )
        (asserts! (get is-active member-data) err-unauthorized)
        (asserts! (<= experience-level u4) err-invalid-parameters)
        
        (map-set skill-offerings skill-id {
            provider: provider,
            community: community,
            skill-name: skill-name,
            description: description,
            experience-level: experience-level,
            hourly-rate: hourly-rate,
            availability: availability,
            is-available: true,
            total-sessions: u0,
            average-rating: u0,
            created-at: current-time
        })
        
        (var-set next-skill-id (+ skill-id u1))
        (ok skill-id)
    )
)

;; Create a mutual aid request
(define-public (create-aid-request
    (community principal)
    (request-type uint)
    (title (string-ascii 100))
    (description (string-ascii 500))
    (urgency uint)
    (estimated-value uint)
)
    (let (
        (requester tx-sender)
        (request-id (var-get next-aid-request-id))
        (current-time u1)
        (member-data (unwrap! (map-get? community-members { community: community, member: requester }) err-unauthorized))
    )
        (asserts! (get is-active member-data) err-unauthorized)
        (asserts! (<= request-type u4) err-invalid-parameters)
        (asserts! (<= urgency u4) err-invalid-parameters)
        
        (map-set mutual-aid-requests request-id {
            requester: requester,
            community: community,
            request-type: request-type,
            title: title,
            description: description,
            urgency: urgency,
            estimated-value: estimated-value,
            status: u1, ;; open
            created-at: current-time,
            fulfilled-by: none,
            fulfilled-at: none
        })
        
        (var-set next-aid-request-id (+ request-id u1))
        (ok request-id)
    )
)

;; Fulfill a mutual aid request
(define-public (fulfill-aid-request (request-id uint))
    (let (
        (fulfiller tx-sender)
        (current-time u1)
        (request (unwrap! (map-get? mutual-aid-requests request-id) err-not-found))
        (member-data (unwrap! (map-get? community-members { community: (get community request), member: fulfiller }) err-unauthorized))
    )
        (asserts! (get is-active member-data) err-unauthorized)
        (asserts! (is-eq (get status request) u1) err-invalid-parameters) ;; must be open
        (asserts! (not (is-eq fulfiller (get requester request))) err-invalid-parameters)
        
        (map-set mutual-aid-requests request-id (merge request {
            status: u3, ;; fulfilled
            fulfilled-by: (some fulfiller),
            fulfilled-at: (some current-time)
        }))
        
        ;; Award contribution points to fulfiller
        (let (
            (fulfiller-data (unwrap! (map-get? community-members { community: (get community request), member: fulfiller }) err-not-found))
            (points-to-award (if (>= (get urgency request) u3) u50 u25))
        )
            (map-set community-members { community: (get community request), member: fulfiller }
                (merge fulfiller-data {
                    contribution-points: (+ (get contribution-points fulfiller-data) points-to-award),
                    reputation-score: (+ (get reputation-score fulfiller-data) u5)
                })
            )
        )
        
        (ok true)
    )
)

;; Private functions

;; Check if resource is available during specified time
(define-private (is-resource-available (resource-id uint) (start-time uint) (end-time uint))
    ;; Simplified availability check
    ;; In a full implementation, this would check against all existing bookings
    true
)

;; Read-only functions

;; Get community information
(define-read-only (get-community (community principal))
    (map-get? communities community)
)

;; Get member information
(define-read-only (get-member (community principal) (member principal))
    (map-get? community-members { community: community, member: member })
)

;; Get resource information
(define-read-only (get-resource (resource-id uint))
    (map-get? resources resource-id)
)

;; Get booking information
(define-read-only (get-booking (booking-id uint))
    (map-get? bookings booking-id)
)

;; Get skill offering information
(define-read-only (get-skill-offering (skill-id uint))
    (map-get? skill-offerings skill-id)
)

;; Get mutual aid request information
(define-read-only (get-aid-request (request-id uint))
    (map-get? mutual-aid-requests request-id)
)

;; Get maintenance request information
(define-read-only (get-maintenance-request (maintenance-id uint))
    (map-get? maintenance-requests maintenance-id)
)

;; Check if member can access community resources
(define-read-only (can-member-access-resources (community principal) (member principal))
    (match (map-get? community-members { community: community, member: member })
        member-data (get is-active member-data)
        false
    )
)

;; Administrative functions

;; Update platform fee (owner only)
(define-public (update-platform-fee-percentage (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee u1000) err-invalid-parameters) ;; Max 10%
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)

;; title: resource-sharing-protocols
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

