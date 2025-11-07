;; Credit Issuance Contract
;; Manages the lifecycle of recharge credits with permanence checks and retirement tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-authorized (err u201))
(define-constant err-credit-not-found (err u202))
(define-constant err-already-retired (err u203))
(define-constant err-invalid-amount (err u204))
(define-constant err-transfer-failed (err u205))
(define-constant err-permanence-check-failed (err u206))
(define-constant err-insufficient-balance (err u207))
(define-constant err-self-transfer (err u208))
(define-constant err-invalid-attestation (err u209))
(define-constant err-credit-already-exists (err u210))

;; Data Variables
(define-data-var credit-counter uint u0)
(define-data-var total-credits-minted uint u0)
(define-data-var total-credits-retired uint u0)
(define-data-var total-volume-credited uint u0)

;; Data Maps
(define-map credits
    uint
    {
        owner: principal,
        attestation-id: uint,
        volume: uint,
        minted-at: uint,
        retired: bool,
        retired-at: (optional uint),
        retired-by: (optional principal),
        last-permanence-check: uint,
        permanence-status: (string-ascii 20)
    }
)

(define-map credit-metadata
    uint
    {
        location-description: (string-utf8 200),
        project-name: (string-utf8 100),
        vintage: uint,
        methodology: (string-ascii 100)
    }
)

(define-map user-balances
    principal
    { active-credits: uint, retired-credits: uint, total-volume: uint }
)

(define-map credit-transfers
    { credit-id: uint, transfer-index: uint }
    { from: principal, to: principal, transferred-at: uint }
)

(define-map permanence-checks
    { credit-id: uint, check-index: uint }
    { 
        checked-at: uint, 
        checker: principal, 
        status: (string-ascii 20),
        notes: (string-utf8 300)
    }
)

(define-map attestation-to-credit
    uint
    uint
)

;; Read-only functions
(define-read-only (get-credit (credit-id uint))
    (map-get? credits credit-id)
)

(define-read-only (get-credit-metadata (credit-id uint))
    (map-get? credit-metadata credit-id)
)

(define-read-only (get-user-balance (user principal))
    (default-to 
        { active-credits: u0, retired-credits: u0, total-volume: u0 }
        (map-get? user-balances user)
    )
)

(define-read-only (get-transfer (credit-id uint) (transfer-index uint))
    (map-get? credit-transfers { credit-id: credit-id, transfer-index: transfer-index })
)

(define-read-only (get-permanence-check (credit-id uint) (check-index uint))
    (map-get? permanence-checks { credit-id: credit-id, check-index: check-index })
)

(define-read-only (get-credit-by-attestation (attestation-id uint))
    (map-get? attestation-to-credit attestation-id)
)

(define-read-only (get-total-stats)
    {
        total-credits-minted: (var-get total-credits-minted),
        total-credits-retired: (var-get total-credits-retired),
        total-volume-credited: (var-get total-volume-credited),
        credit-counter: (var-get credit-counter)
    }
)

(define-read-only (is-credit-retired (credit-id uint))
    (match (map-get? credits credit-id)
        credit (get retired credit)
        false
    )
)

;; Private helper functions
(define-private (update-user-balance (user principal) (volume uint) (is-mint bool))
    (let
        (
            (current-balance (get-user-balance user))
        )
        (if is-mint
            (map-set user-balances user {
                active-credits: (+ (get active-credits current-balance) u1),
                retired-credits: (get retired-credits current-balance),
                total-volume: (+ (get total-volume current-balance) volume)
            })
            (map-set user-balances user {
                active-credits: (- (get active-credits current-balance) u1),
                retired-credits: (+ (get retired-credits current-balance) u1),
                total-volume: (get total-volume current-balance)
            })
        )
    )
)

;; Public functions
(define-public (mint-credit
    (attestation-id uint)
    (volume uint)
    (owner principal)
    (location-description (string-utf8 200))
    (project-name (string-utf8 100))
    (methodology (string-ascii 100))
)
    (let
        (
            (credit-id (+ (var-get credit-counter) u1))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> volume u0) err-invalid-amount)
        (asserts! (is-none (map-get? attestation-to-credit attestation-id)) err-credit-already-exists)
        
        (map-set credits credit-id {
            owner: owner,
            attestation-id: attestation-id,
            volume: volume,
            minted-at: stacks-block-height,
            retired: false,
            retired-at: none,
            retired-by: none,
            last-permanence-check: stacks-block-height,
            permanence-status: "verified"
        })
        
        (map-set credit-metadata credit-id {
            location-description: location-description,
            project-name: project-name,
            vintage: stacks-block-height,
            methodology: methodology
        })
        
        (map-set attestation-to-credit attestation-id credit-id)
        
        (update-user-balance owner volume true)
        
        (var-set credit-counter credit-id)
        (var-set total-credits-minted (+ (var-get total-credits-minted) u1))
        (var-set total-volume-credited (+ (var-get total-volume-credited) volume))
        
        (ok credit-id)
    )
)

(define-public (transfer-credit
    (credit-id uint)
    (recipient principal)
    (transfer-index uint)
)
    (let
        (
            (credit (unwrap! (map-get? credits credit-id) err-credit-not-found))
        )
        (asserts! (is-eq tx-sender (get owner credit)) err-not-authorized)
        (asserts! (not (get retired credit)) err-already-retired)
        (asserts! (not (is-eq tx-sender recipient)) err-self-transfer)
        
        (map-set credit-transfers
            { credit-id: credit-id, transfer-index: transfer-index }
            { from: tx-sender, to: recipient, transferred-at: stacks-block-height }
        )
        
        (map-set credits credit-id 
            (merge credit { owner: recipient })
        )
        
        (update-user-balance tx-sender (get volume credit) false)
        (update-user-balance recipient (get volume credit) true)
        
        (ok true)
    )
)

(define-public (retire-credit (credit-id uint))
    (let
        (
            (credit (unwrap! (map-get? credits credit-id) err-credit-not-found))
        )
        (asserts! (is-eq tx-sender (get owner credit)) err-not-authorized)
        (asserts! (not (get retired credit)) err-already-retired)
        
        (map-set credits credit-id 
            (merge credit { 
                retired: true, 
                retired-at: (some stacks-block-height),
                retired-by: (some tx-sender)
            })
        )
        
        (update-user-balance tx-sender (get volume credit) false)
        (var-set total-credits-retired (+ (var-get total-credits-retired) u1))
        
        (ok true)
    )
)

(define-public (perform-permanence-check
    (credit-id uint)
    (check-index uint)
    (status (string-ascii 20))
    (notes (string-utf8 300))
)
    (let
        (
            (credit (unwrap! (map-get? credits credit-id) err-credit-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (not (get retired credit)) err-already-retired)
        
        (map-set permanence-checks
            { credit-id: credit-id, check-index: check-index }
            {
                checked-at: stacks-block-height,
                checker: tx-sender,
                status: status,
                notes: notes
            }
        )
        
        (map-set credits credit-id 
            (merge credit { 
                last-permanence-check: stacks-block-height,
                permanence-status: status
            })
        )
        
        (ok true)
    )
)

(define-public (bulk-mint-credits
    (attestation-ids (list 10 uint))
    (volumes (list 10 uint))
    (owners (list 10 principal))
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (len attestation-ids))
    )
)

(define-public (update-credit-owner
    (credit-id uint)
    (new-owner principal)
)
    (let
        (
            (credit (unwrap! (map-get? credits credit-id) err-credit-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (not (get retired credit)) err-already-retired)
        
        (map-set credits credit-id 
            (merge credit { owner: new-owner })
        )
        
        (ok true)
    )
)

(define-public (revoke-credit (credit-id uint))
    (let
        (
            (credit (unwrap! (map-get? credits credit-id) err-credit-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (not (get retired credit)) err-already-retired)
        
        (map-set credits credit-id 
            (merge credit { 
                retired: true,
                retired-at: (some stacks-block-height),
                retired-by: (some contract-owner),
                permanence-status: "revoked"
            })
        )
        
        (update-user-balance (get owner credit) (get volume credit) false)
        (var-set total-credits-retired (+ (var-get total-credits-retired) u1))
        
        (ok true)
    )
)

;; title: credit-issuance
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

