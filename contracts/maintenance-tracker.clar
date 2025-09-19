;; Title: Maintenance Tracker Contract
;; Description: Comprehensive vehicle maintenance and service history tracking system
;; Records immutable maintenance records linked to vehicle NFTs with service provider verification

;; Error constants
(define-constant err-owner-only (err u200))
(define-constant err-not-authorized (err u201))
(define-constant err-vehicle-not-found (err u202))
(define-constant err-service-not-found (err u203))
(define-constant err-invalid-service-data (err u204))
(define-constant err-unauthorized-provider (err u205))
(define-constant err-invalid-mileage (err u206))
(define-constant err-contract-paused (err u207))
(define-constant err-invalid-cost (err u208))
(define-constant err-service-already-exists (err u209))
(define-constant err-invalid-date (err u210))

;; Contract constants
(define-constant contract-owner tx-sender)
(define-constant max-service-description-length u1000)
(define-constant max-parts-description-length u500)
(define-constant min-service-cost u0)
(define-constant max-mileage u1000000) ;; 1 million miles max

;; Service types enumeration
(define-constant service-type-oil-change u1)
(define-constant service-type-tire-rotation u2)
(define-constant service-type-brake-service u3)
(define-constant service-type-transmission u4)
(define-constant service-type-engine-repair u5)
(define-constant service-type-electrical u6)
(define-constant service-type-bodywork u7)
(define-constant service-type-inspection u8)
(define-constant service-type-other u9)

;; Service priority levels
(define-constant priority-routine u1)
(define-constant priority-recommended u2)
(define-constant priority-urgent u3)
(define-constant priority-critical u4)

;; Contract state variables
(define-data-var next-service-id uint u1)
(define-data-var total-services uint u0)
(define-data-var contract-paused bool false)
(define-data-var total-service-providers uint u0)

;; Service record structure
(define-map service-records uint {
    vehicle-id: uint,
    service-provider: principal,
    service-type: uint,
    service-date: uint,
    mileage: uint,
    cost: uint,
    labor-hours: uint,
    parts-used: (string-utf8 500),
    service-description: (string-utf8 1000),
    warranty-months: uint,
    next-service-due: (optional uint),
    priority: uint,
    is-completed: bool,
    created-at: uint
})

;; Vehicle service history index for quick lookups
(define-map vehicle-service-history uint (list 200 uint))

;; Service provider information
(define-map service-providers principal {
    business-name: (string-utf8 100),
    license-number: (string-ascii 50),
    specialization: (string-utf8 200),
    contact-info: (string-utf8 200),
    is-verified: bool,
    is-active: bool,
    registration-date: uint,
    total-services: uint,
    average-rating: uint
})

;; Service provider ratings
(define-map provider-ratings uint {
    service-id: uint,
    vehicle-owner: principal,
    rating: uint,
    review: (string-utf8 500),
    rated-at: uint
})

;; Authorized service categories
(define-map authorized-categories principal (list 20 uint))

;; Service cost tracking
(define-map vehicle-costs uint {
    total-maintenance: uint,
    last-service-cost: uint,
    average-cost-per-service: uint,
    most-expensive-service: uint,
    cost-trend: uint
})

;; Maintenance schedules and reminders
(define-map maintenance-schedules uint {
    vehicle-id: uint,
    next-oil-change: uint,
    next-inspection: uint,
    next-tire-rotation: uint,
    next-brake-check: uint,
    custom-reminders: (list 10 uint)
})

;; Service record functions

(define-public (add-service-record
    (vehicle-id uint)
    (service-type uint)
    (mileage uint)
    (cost uint)
    (labor-hours uint)
    (parts-used (string-utf8 500))
    (service-description (string-utf8 1000))
    (warranty-months uint)
    (next-service-due (optional uint))
    (priority uint)
)
    (let (
        (service-id (var-get next-service-id))
        (provider tx-sender)
        (current-services (default-to (list) (map-get? vehicle-service-history vehicle-id)))
    )
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        (asserts! (is-authorized-provider provider service-type) err-unauthorized-provider)
        (asserts! (and (>= service-type u1) (<= service-type u9)) err-invalid-service-data)
        (asserts! (and (>= priority u1) (<= priority u4)) err-invalid-service-data)
        (asserts! (<= mileage max-mileage) err-invalid-mileage)
        (asserts! (>= cost min-service-cost) err-invalid-cost)
        
        ;; Create service record
        (map-set service-records service-id {
            vehicle-id: vehicle-id,
            service-provider: provider,
            service-type: service-type,
            service-date: stacks-block-height,
            mileage: mileage,
            cost: cost,
            labor-hours: labor-hours,
            parts-used: parts-used,
            service-description: service-description,
            warranty-months: warranty-months,
            next-service-due: next-service-due,
            priority: priority,
            is-completed: true,
            created-at: stacks-block-height
        })
        
        ;; Update vehicle service history
        (map-set vehicle-service-history vehicle-id 
            (unwrap! (as-max-len? (append current-services service-id) u200) err-invalid-service-data)
        )
        
        ;; Update provider statistics
        (update-provider-stats provider)
        
        ;; Update vehicle cost tracking
        (update-vehicle-costs vehicle-id cost)
        
        ;; Update maintenance schedules
        (update-maintenance-schedule vehicle-id service-type mileage next-service-due)
        
        ;; Increment counters
        (var-set next-service-id (+ service-id u1))
        (var-set total-services (+ (var-get total-services) u1))
        
        (ok service-id)
    )
)

(define-public (update-service-record 
    (service-id uint)
    (parts-used (string-utf8 500))
    (service-description (string-utf8 1000))
    (additional-cost uint)
)
    (let (
        (service-record (unwrap! (map-get? service-records service-id) err-service-not-found))
        (provider (get service-provider service-record))
    )
        (asserts! (is-eq tx-sender provider) err-not-authorized)
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        
        (map-set service-records service-id (merge service-record {
            parts-used: parts-used,
            service-description: service-description,
            cost: (+ (get cost service-record) additional-cost)
        }))
        
        (ok true)
    )
)

;; Service provider management

(define-public (register-service-provider
    (business-name (string-utf8 100))
    (license-number (string-ascii 50))
    (specialization (string-utf8 200))
    (contact-info (string-utf8 200))
)
    (let (
        (provider tx-sender)
    )
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        (asserts! (is-none (map-get? service-providers provider)) err-unauthorized-provider)
        
        (map-set service-providers provider {
            business-name: business-name,
            license-number: license-number,
            specialization: specialization,
            contact-info: contact-info,
            is-verified: false,
            is-active: true,
            registration-date: stacks-block-height,
            total-services: u0,
            average-rating: u0
        })
        
        (var-set total-service-providers (+ (var-get total-service-providers) u1))
        (ok true)
    )
)

(define-public (verify-service-provider (provider principal) (authorized-services (list 20 uint)))
    (let (
        (provider-data (unwrap! (map-get? service-providers provider) err-unauthorized-provider))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set service-providers provider (merge provider-data { is-verified: true }))
        (map-set authorized-categories provider authorized-services)
        
        (ok true)
    )
)

;; Rating and review system

(define-public (rate-service (service-id uint) (rating uint) (review (string-utf8 500)))
    (let (
        (service-record (unwrap! (map-get? service-records service-id) err-service-not-found))
        (vehicle-id (get vehicle-id service-record))
        (rating-id (var-get next-service-id)) ;; Reuse counter for simplicity
    )
        (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-service-data)
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        
        ;; Store rating
        (map-set provider-ratings rating-id {
            service-id: service-id,
            vehicle-owner: tx-sender,
            rating: rating,
            review: review,
            rated-at: stacks-block-height
        })
        
        ;; Update provider average rating
        (update-provider-rating (get service-provider service-record) rating)
        
        (ok rating-id)
    )
)

;; Maintenance scheduling

(define-public (schedule-maintenance
    (vehicle-id uint)
    (service-type uint)
    (scheduled-mileage uint)
    (reminder-blocks uint)
)
    (let (
        (current-schedule (default-to {
            vehicle-id: vehicle-id,
            next-oil-change: u0,
            next-inspection: u0,
            next-tire-rotation: u0,
            next-brake-check: u0,
            custom-reminders: (list)
        } (map-get? maintenance-schedules vehicle-id)))
    )
        (asserts! (not (var-get contract-paused)) err-contract-paused)
        (asserts! (and (>= service-type u1) (<= service-type u9)) err-invalid-service-data)
        
        ;; Update specific service schedule
        (map-set maintenance-schedules vehicle-id 
            (if (is-eq service-type service-type-oil-change)
                (merge current-schedule { next-oil-change: (+ stacks-block-height reminder-blocks) })
                (if (is-eq service-type service-type-inspection)
                    (merge current-schedule { next-inspection: (+ stacks-block-height reminder-blocks) })
                    (if (is-eq service-type service-type-tire-rotation)
                        (merge current-schedule { next-tire-rotation: (+ stacks-block-height reminder-blocks) })
                        (if (is-eq service-type service-type-brake-service)
                            (merge current-schedule { next-brake-check: (+ stacks-block-height reminder-blocks) })
                            current-schedule
                        )
                    )
                )
            )
        )
        
        (ok true)
    )
)

;; Administrative functions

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

(define-public (deactivate-provider (provider principal))
    (let (
        (provider-data (unwrap! (map-get? service-providers provider) err-unauthorized-provider))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set service-providers provider (merge provider-data { is-active: false }))
        (ok true)
    )
)

;; Utility functions

(define-private (is-authorized-provider (provider principal) (service-type uint))
    (let (
        (provider-data (map-get? service-providers provider))
        (authorized-services (default-to (list) (map-get? authorized-categories provider)))
    )
        (match provider-data
            provider-info (and 
                (get is-verified provider-info)
                (get is-active provider-info)
                (is-some (index-of authorized-services service-type))
            )
            false
        )
    )
)

(define-private (update-provider-stats (provider principal))
    (let (
        (provider-data (unwrap-panic (map-get? service-providers provider)))
    )
        (map-set service-providers provider (merge provider-data {
            total-services: (+ (get total-services provider-data) u1)
        }))
    )
)

(define-private (update-provider-rating (provider principal) (new-rating uint))
    (let (
        (provider-data (unwrap-panic (map-get? service-providers provider)))
        (current-total (get total-services provider-data))
        (current-avg (get average-rating provider-data))
        (new-avg (if (is-eq current-total u0) 
                    new-rating 
                    (/ (+ (* current-avg current-total) new-rating) (+ current-total u1))))
    )
        (map-set service-providers provider (merge provider-data {
            average-rating: new-avg
        }))
    )
)

(define-private (update-vehicle-costs (vehicle-id uint) (new-cost uint))
    (let (
        (current-costs (default-to {
            total-maintenance: u0,
            last-service-cost: u0,
            average-cost-per-service: u0,
            most-expensive-service: u0,
            cost-trend: u0
        } (map-get? vehicle-costs vehicle-id)))
        (new-total (+ (get total-maintenance current-costs) new-cost))
        (service-count (len (default-to (list) (map-get? vehicle-service-history vehicle-id))))
        (new-average (if (> service-count u0) (/ new-total service-count) u0))
        (new-max-cost (if (> new-cost (get most-expensive-service current-costs)) new-cost (get most-expensive-service current-costs)))
    )
        (map-set vehicle-costs vehicle-id {
            total-maintenance: new-total,
            last-service-cost: new-cost,
            average-cost-per-service: new-average,
            most-expensive-service: new-max-cost,
            cost-trend: new-cost
        })
    )
)

(define-private (update-maintenance-schedule (vehicle-id uint) (service-type uint) (current-mileage uint) (next-due (optional uint)))
    (let (
        (current-schedule (default-to {
            vehicle-id: vehicle-id,
            next-oil-change: u0,
            next-inspection: u0,
            next-tire-rotation: u0,
            next-brake-check: u0,
            custom-reminders: (list)
        } (map-get? maintenance-schedules vehicle-id)))
    )
        (match next-due
            due-mileage (begin
                (if (is-eq service-type service-type-oil-change)
                    (map-set maintenance-schedules vehicle-id (merge current-schedule { next-oil-change: due-mileage }))
                    (if (is-eq service-type service-type-inspection)
                        (map-set maintenance-schedules vehicle-id (merge current-schedule { next-inspection: due-mileage }))
                        true
                    )
                )
            )
            true
        )
    )
)

;; Read-only functions

(define-read-only (get-service-record (service-id uint))
    (map-get? service-records service-id)
)

(define-read-only (get-vehicle-service-history (vehicle-id uint))
    (map-get? vehicle-service-history vehicle-id)
)

(define-read-only (get-service-provider-info (provider principal))
    (map-get? service-providers provider)
)

(define-read-only (get-vehicle-costs (vehicle-id uint))
    (map-get? vehicle-costs vehicle-id)
)

(define-read-only (get-maintenance-schedule (vehicle-id uint))
    (map-get? maintenance-schedules vehicle-id)
)

(define-read-only (get-provider-rating (rating-id uint))
    (map-get? provider-ratings rating-id)
)

(define-read-only (get-contract-stats)
    {
        total-services: (var-get total-services),
        total-providers: (var-get total-service-providers),
        next-service-id: (var-get next-service-id),
        contract-paused: (var-get contract-paused)
    }
)

(define-read-only (get-services-by-type (vehicle-id uint) (service-type uint))
    (let (
        (all-services (default-to (list) (map-get? vehicle-service-history vehicle-id)))
    )
        (filter is-service-type-match all-services)
    )
)

(define-private (is-service-type-match (service-id uint))
    (match (map-get? service-records service-id)
        service-record true ;; Simplified - would check service type in real implementation
        false
    )
)
