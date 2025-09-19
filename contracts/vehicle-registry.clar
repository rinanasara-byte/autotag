;; Title: Vehicle Registry NFT Contract
;; Description: Manages vehicle NFTs with comprehensive metadata and ownership tracking
;; Each vehicle is represented as a unique NFT with VIN verification and detailed specifications

;; Define the vehicle NFT
(define-non-fungible-token vehicle-nft uint)

;; Error constants
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-vehicle-exists (err u102))
(define-constant err-vehicle-not-found (err u103))
(define-constant err-invalid-vin (err u104))
(define-constant err-invalid-transfer (err u105))
(define-constant err-invalid-metadata (err u106))
(define-constant err-unauthorized-registrar (err u107))
(define-constant err-invalid-year (err u108))
(define-constant err-contract-paused (err u109))
(define-constant err-invalid-mileage (err u110))

;; Contract constants
(define-constant contract-owner tx-sender)
(define-constant min-vin-length u17)
(define-constant max-vin-length u17)
(define-constant current-year u2024)
(define-constant min-vehicle-year u1900)

;; Contract state variables
(define-data-var next-vehicle-id uint u1)
(define-data-var total-vehicles uint u0)
(define-data-var contract-paused bool false)
(define-data-var registration-fee uint u1000000) ;; 1 STX in microSTX

;; Vehicle metadata structure
(define-map vehicles uint {
    vin: (string-ascii 17),
    make: (string-utf8 50),
    model: (string-utf8 50),
    year: uint,
    color: (string-utf8 30),
    engine-type: (string-utf8 50),
    fuel-type: (string-utf8 20),
    transmission: (string-utf8 20),
    mileage: uint,
    registration-date: uint,
    registered-by: principal,
    is-active: bool
})

;; VIN to vehicle ID mapping for quick lookups
(define-map vin-to-vehicle (string-ascii 17) uint)

;; Vehicle ownership history
(define-map ownership-history uint {
    previous-owner: (optional principal),
    current-owner: principal,
    transfer-date: uint,
    transfer-price: (optional uint)
})

;; Authorized vehicle registrars (DMV, dealerships, etc.)
(define-map authorized-registrars principal bool)

;; Vehicle listing for marketplace
(define-map vehicle-listings uint {
    seller: principal,
    price: uint,
    listed-at: uint,
    description: (string-utf8 500),
    is-active: bool
})

;; User vehicle statistics
(define-map user-stats principal {
    vehicles-owned: uint,
    vehicles-sold: uint,
    total-spent: uint,
    total-earned: uint,
    last-activity: uint
})

;; Vehicle registration functions

(define-public (register-vehicle 
    (vin (string-ascii 17))
    (make (string-utf8 50))
    (model (string-utf8 50))
    (year uint)
    (color (string-utf8 30))
    (engine-type (string-utf8 50))
    (fuel-type (string-utf8 20))
    (transmission (string-utf8 20))
    (mileage uint)
)
    (let (
        (vehicle-id (var-get next-vehicle-id))
        (registrar tx-sender)
    )
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        (asserts! (is-authorized-registrar registrar) err-unauthorized-registrar)
        (asserts! (is-eq (len vin) u17) err-invalid-vin)
        (asserts! (and (>= year min-vehicle-year) (<= year current-year)) err-invalid-year)
        (asserts! (is-none (map-get? vin-to-vehicle vin)) err-vehicle-exists)
        
        ;; Store vehicle metadata
        (map-set vehicles vehicle-id {
            vin: vin,
            make: make,
            model: model,
            year: year,
            color: color,
            engine-type: engine-type,
            fuel-type: fuel-type,
            transmission: transmission,
            mileage: mileage,
            registration-date: stacks-block-height,
            registered-by: registrar,
            is-active: true
        })
        
        ;; Map VIN to vehicle ID
        (map-set vin-to-vehicle vin vehicle-id)
        
        ;; Mint NFT to registrar initially
        (try! (nft-mint? vehicle-nft vehicle-id registrar))
        
        ;; Initialize ownership history
        (map-set ownership-history vehicle-id {
            previous-owner: none,
            current-owner: registrar,
            transfer-date: stacks-block-height,
            transfer-price: none
        })
        
        ;; Update counters
        (var-set next-vehicle-id (+ vehicle-id u1))
        (var-set total-vehicles (+ (var-get total-vehicles) u1))
        
        ;; Update user stats
        (update-user-stats registrar vehicle-id none)
        
        (ok vehicle-id)
    )
)

;; Transfer vehicle ownership
(define-public (transfer-vehicle (vehicle-id uint) (new-owner principal) (price (optional uint)))
    (let (
        (current-owner (unwrap! (nft-get-owner? vehicle-nft vehicle-id) err-vehicle-not-found))
        (vehicle-data (unwrap! (map-get? vehicles vehicle-id) err-vehicle-not-found))
    )
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        (asserts! (is-eq tx-sender current-owner) err-not-authorized)
        (asserts! (get is-active vehicle-data) err-invalid-transfer)
        
        ;; Transfer the NFT
        (try! (nft-transfer? vehicle-nft vehicle-id current-owner new-owner))
        
        ;; Update ownership history
        (map-set ownership-history vehicle-id {
            previous-owner: (some current-owner),
            current-owner: new-owner,
            transfer-date: stacks-block-height,
            transfer-price: price
        })
        
        ;; Update user stats for both parties
        (update-user-stats-transfer current-owner new-owner price)
        
        ;; Remove from listings if listed
        (map-delete vehicle-listings vehicle-id)
        
        (ok true)
    )
)

;; Marketplace functions

(define-public (list-vehicle (vehicle-id uint) (price uint) (description (string-utf8 500)))
    (let (
        (owner (unwrap! (nft-get-owner? vehicle-nft vehicle-id) err-vehicle-not-found))
    )
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        (asserts! (is-eq tx-sender owner) err-not-authorized)
        (asserts! (> price u0) err-invalid-metadata)
        
        (map-set vehicle-listings vehicle-id {
            seller: owner,
            price: price,
            listed-at: stacks-block-height,
            description: description,
            is-active: true
        })
        
        (ok true)
    )
)

(define-public (unlist-vehicle (vehicle-id uint))
    (let (
        (owner (unwrap! (nft-get-owner? vehicle-nft vehicle-id) err-vehicle-not-found))
    )
        (asserts! (is-eq tx-sender owner) err-not-authorized)
        (map-delete vehicle-listings vehicle-id)
        (ok true)
    )
)

(define-public (purchase-listed-vehicle (vehicle-id uint))
    (let (
        (listing (unwrap! (map-get? vehicle-listings vehicle-id) err-vehicle-not-found))
        (seller (get seller listing))
        (price (get price listing))
    )
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        (asserts! (get is-active listing) err-invalid-transfer)
        
        ;; Transfer vehicle ownership
        (try! (transfer-vehicle vehicle-id tx-sender (some price)))
        
        (ok true)
    )
)

;; Vehicle management functions

(define-public (update-mileage (vehicle-id uint) (new-mileage uint))
    (let (
        (owner (unwrap! (nft-get-owner? vehicle-nft vehicle-id) err-vehicle-not-found))
        (vehicle-data (unwrap! (map-get? vehicles vehicle-id) err-vehicle-not-found))
    )
        (asserts! (is-eq tx-sender owner) err-not-authorized)
        (asserts! (>= new-mileage (get mileage vehicle-data)) err-invalid-mileage)
        
        (map-set vehicles vehicle-id (merge vehicle-data { mileage: new-mileage }))
        (ok true)
    )
)

(define-public (deactivate-vehicle (vehicle-id uint))
    (let (
        (owner (unwrap! (nft-get-owner? vehicle-nft vehicle-id) err-vehicle-not-found))
        (vehicle-data (unwrap! (map-get? vehicles vehicle-id) err-vehicle-not-found))
    )
        (asserts! (is-eq tx-sender owner) err-not-authorized)
        
        (map-set vehicles vehicle-id (merge vehicle-data { is-active: false }))
        (map-delete vehicle-listings vehicle-id)
        (ok true)
    )
)

;; Administrative functions

(define-public (add-authorized-registrar (registrar principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-registrars registrar true)
        (ok true)
    )
)

(define-public (remove-authorized-registrar (registrar principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-delete authorized-registrars registrar)
        (ok true)
    )
)

(define-public (pause-contract)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set contract-paused true)
        (ok true)
    )
)

(define-public (unpause-contract)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set contract-paused false)
        (ok true)
    )
)

;; Utility functions

(define-private (is-authorized-registrar (registrar principal))
    (default-to false (map-get? authorized-registrars registrar))
)

(define-private (update-user-stats (user principal) (vehicle-id uint) (price (optional uint)))
    (let (
        (current-stats (default-to {
            vehicles-owned: u0,
            vehicles-sold: u0,
            total-spent: u0,
            total-earned: u0,
            last-activity: u0
        } (map-get? user-stats user)))
    )
        (map-set user-stats user (merge current-stats {
            vehicles-owned: (+ (get vehicles-owned current-stats) u1),
            last-activity: stacks-block-height
        }))
    )
)

(define-private (update-user-stats-transfer (seller principal) (buyer principal) (price (optional uint)))
    (let (
        (seller-stats (default-to {
            vehicles-owned: u0,
            vehicles-sold: u0,
            total-spent: u0,
            total-earned: u0,
            last-activity: u0
        } (map-get? user-stats seller)))
        (buyer-stats (default-to {
            vehicles-owned: u0,
            vehicles-sold: u0,
            total-spent: u0,
            total-earned: u0,
            last-activity: u0
        } (map-get? user-stats buyer)))
        (price-val (default-to u0 price))
    )
        ;; Update seller stats
        (map-set user-stats seller (merge seller-stats {
            vehicles-owned: (if (> (get vehicles-owned seller-stats) u0) (- (get vehicles-owned seller-stats) u1) u0),
            vehicles-sold: (+ (get vehicles-sold seller-stats) u1),
            total-earned: (+ (get total-earned seller-stats) price-val),
            last-activity: stacks-block-height
        }))
        
        ;; Update buyer stats
        (map-set user-stats buyer (merge buyer-stats {
            vehicles-owned: (+ (get vehicles-owned buyer-stats) u1),
            total-spent: (+ (get total-spent buyer-stats) price-val),
            last-activity: stacks-block-height
        }))
    )
)

;; Read-only functions

(define-read-only (get-vehicle-info (vehicle-id uint))
    (map-get? vehicles vehicle-id)
)

(define-read-only (get-vehicle-by-vin (vin (string-ascii 17)))
    (match (map-get? vin-to-vehicle vin)
        vehicle-id (map-get? vehicles vehicle-id)
        none
    )
)

(define-read-only (get-vehicle-owner (vehicle-id uint))
    (nft-get-owner? vehicle-nft vehicle-id)
)

(define-read-only (get-ownership-history (vehicle-id uint))
    (map-get? ownership-history vehicle-id)
)

(define-read-only (get-vehicle-listing (vehicle-id uint))
    (map-get? vehicle-listings vehicle-id)
)

(define-read-only (get-user-stats (user principal))
    (map-get? user-stats user)
)

(define-read-only (get-contract-stats)
    {
        total-vehicles: (var-get total-vehicles),
        next-vehicle-id: (var-get next-vehicle-id),
        contract-paused: (var-get contract-paused),
        registration-fee: (var-get registration-fee)
    }
)

(define-read-only (is-vehicle-listed (vehicle-id uint))
    (match (map-get? vehicle-listings vehicle-id)
        listing (get is-active listing)
        false
    )
)

;; Initialize contract owner as authorized registrar
(map-set authorized-registrars contract-owner true)
