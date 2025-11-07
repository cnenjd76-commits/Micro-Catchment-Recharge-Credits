;; Recharge Attestation Contract
;; Records and validates groundwater recharge events from hydrologists and IoT sensors

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-attestation (err u102))
(define-constant err-already-verified (err u103))
(define-constant err-attestation-not-found (err u104))
(define-constant err-already-disputed (err u105))
(define-constant err-invalid-volume (err u106))
(define-constant err-attester-not-registered (err u107))
(define-constant err-already-registered (err u108))

;; Data Variables
(define-data-var attestation-counter uint u0)
(define-data-var attester-counter uint u0)

;; Data Maps
(define-map attestations
    uint
    {
        attester: principal,
        location-lat: int,
        location-lon: int,
        volume: uint,
        timestamp: uint,
        verified: bool,
        disputed: bool,
        verification-count: uint,
        device-type: (string-ascii 50)
    }
)

(define-map attestation-metadata
    uint
    {
        notes: (string-utf8 500),
        sensor-data: (string-ascii 200),
        methodology: (string-ascii 100)
    }
)

(define-map registered-attesters
    principal
    {
        attester-type: (string-ascii 20),
        certification-id: (string-ascii 100),
        registration-date: uint,
        active: bool,
        attestation-count: uint
    }
)

(define-map verifications
    { attestation-id: uint, verifier: principal }
    { verified-at: uint, signature: (string-ascii 130) }
)

(define-map disputes
    uint
    { disputer: principal, reason: (string-utf8 300), disputed-at: uint, resolved: bool }
)

;; Read-only functions
(define-read-only (get-attestation (attestation-id uint))
    (map-get? attestations attestation-id)
)

(define-read-only (get-attestation-metadata (attestation-id uint))
    (map-get? attestation-metadata attestation-id)
)

(define-read-only (get-attester-info (attester principal))
    (map-get? registered-attesters attester)
)

(define-read-only (get-verification (attestation-id uint) (verifier principal))
    (map-get? verifications { attestation-id: attestation-id, verifier: verifier })
)

(define-read-only (get-dispute (attestation-id uint))
    (map-get? disputes attestation-id)
)

(define-read-only (get-attestation-count)
    (var-get attestation-counter)
)

(define-read-only (get-attester-count)
    (var-get attester-counter)
)

(define-read-only (is-attester-registered (attester principal))
    (is-some (map-get? registered-attesters attester))
)

;; Public functions
(define-public (register-attester 
    (attester principal)
    (attester-type (string-ascii 20))
    (certification-id (string-ascii 100))
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? registered-attesters attester)) err-already-registered)
        (map-set registered-attesters attester {
            attester-type: attester-type,
            certification-id: certification-id,
            registration-date: stacks-block-height,
            active: true,
            attestation-count: u0
        })
        (var-set attester-counter (+ (var-get attester-counter) u1))
        (ok true)
    )
)

(define-public (submit-attestation
    (location-lat int)
    (location-lon int)
    (volume uint)
    (device-type (string-ascii 50))
    (notes (string-utf8 500))
    (sensor-data (string-ascii 200))
    (methodology (string-ascii 100))
)
    (let
        (
            (attestation-id (+ (var-get attestation-counter) u1))
            (attester-info (unwrap! (map-get? registered-attesters tx-sender) err-attester-not-registered))
        )
        (asserts! (get active attester-info) err-not-authorized)
        (asserts! (> volume u0) err-invalid-volume)
        
        (map-set attestations attestation-id {
            attester: tx-sender,
            location-lat: location-lat,
            location-lon: location-lon,
            volume: volume,
            timestamp: stacks-block-height,
            verified: false,
            disputed: false,
            verification-count: u0,
            device-type: device-type
        })
        
        (map-set attestation-metadata attestation-id {
            notes: notes,
            sensor-data: sensor-data,
            methodology: methodology
        })
        
        (map-set registered-attesters tx-sender 
            (merge attester-info { attestation-count: (+ (get attestation-count attester-info) u1) })
        )
        
        (var-set attestation-counter attestation-id)
        (ok attestation-id)
    )
)

(define-public (verify-attestation
    (attestation-id uint)
    (signature (string-ascii 130))
)
    (let
        (
            (attestation (unwrap! (map-get? attestations attestation-id) err-attestation-not-found))
            (verifier-info (unwrap! (map-get? registered-attesters tx-sender) err-attester-not-registered))
        )
        (asserts! (get active verifier-info) err-not-authorized)
        (asserts! (not (get disputed attestation)) err-already-disputed)
        (asserts! (is-none (map-get? verifications { attestation-id: attestation-id, verifier: tx-sender })) err-already-verified)
        
        (map-set verifications 
            { attestation-id: attestation-id, verifier: tx-sender }
            { verified-at: stacks-block-height, signature: signature }
        )
        
        (let ((new-verification-count (+ (get verification-count attestation) u1)))
            (map-set attestations attestation-id 
                (merge attestation { 
                    verification-count: new-verification-count,
                    verified: (>= new-verification-count u2)
                })
            )
        )
        
        (ok true)
    )
)

(define-public (dispute-attestation
    (attestation-id uint)
    (reason (string-utf8 300))
)
    (let
        (
            (attestation (unwrap! (map-get? attestations attestation-id) err-attestation-not-found))
            (disputer-info (unwrap! (map-get? registered-attesters tx-sender) err-attester-not-registered))
        )
        (asserts! (get active disputer-info) err-not-authorized)
        (asserts! (not (get disputed attestation)) err-already-disputed)
        
        (map-set disputes attestation-id {
            disputer: tx-sender,
            reason: reason,
            disputed-at: stacks-block-height,
            resolved: false
        })
        
        (map-set attestations attestation-id 
            (merge attestation { disputed: true, verified: false })
        )
        
        (ok true)
    )
)

(define-public (resolve-dispute
    (attestation-id uint)
    (accept bool)
)
    (let
        (
            (dispute (unwrap! (map-get? disputes attestation-id) err-attestation-not-found))
            (attestation (unwrap! (map-get? attestations attestation-id) err-attestation-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (not (get resolved dispute)) err-already-verified)
        
        (map-set disputes attestation-id 
            (merge dispute { resolved: true })
        )
        
        (if accept
            (map-set attestations attestation-id 
                (merge attestation { disputed: false })
            )
            true
        )
        
        (ok true)
    )
)

(define-public (deactivate-attester (attester principal))
    (let
        (
            (attester-info (unwrap! (map-get? registered-attesters attester) err-attester-not-registered))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set registered-attesters attester 
            (merge attester-info { active: false })
        )
        (ok true)
    )
)

(define-public (reactivate-attester (attester principal))
    (let
        (
            (attester-info (unwrap! (map-get? registered-attesters attester) err-attester-not-registered))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set registered-attesters attester 
            (merge attester-info { active: true })
        )
        (ok true)
    )
)

;; title: recharge-attestation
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

