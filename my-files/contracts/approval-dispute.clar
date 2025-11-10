;; WorkSure Mutual Approval & Dispute Resolution
;; Requires both parties to approve before release, escalates to DAO or verifier on disagreement

(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-INVALID-STATE (err u400))
(define-constant ERR-ALREADY-APPROVED (err u407))
(define-constant ERR-ALREADY-ESCALATED (err u408))
(define-constant ERR-NO-VERIFIER (err u409))

;; Approval states
(define-constant APPROVAL-PENDING u1)
(define-constant APPROVAL-PARTIAL u2)
(define-constant APPROVAL-COMPLETE u3)
(define-constant APPROVAL-ESCALATED u4)
(define-constant APPROVAL-RESOLVED u5)

;; Resolution methods
(define-constant RESOLUTION-NONE u0)
(define-constant RESOLUTION-VERIFIER u1)
(define-constant RESOLUTION-DAO u2)

;; Contract owner for DAO control
(define-constant CONTRACT-OWNER tx-sender)

;; Data structures

;; Approval tracking per milestone
(define-map approval-records
  { project-id: uint, milestone-id: uint }
  {
    freelancer-approved: bool,
    client-approved: bool,
    freelancer-approved-at: uint,
    client-approved-at: uint,
    state: uint,
    escalated: bool,
    resolution-method: uint
  }
)

;; Trusted verifiers registry
(define-map trusted-verifiers principal bool)

;; Escalation records
(define-map escalations
  { project-id: uint, milestone-id: uint }
  {
    escalated-at: uint,
    escalated-by: principal,
    reason: (string-ascii 256),
    verifier-assigned: (optional principal),
    dao-vote-id: (optional uint),
    resolved: bool,
    resolution-decision: bool
  }
)

;; Verifier assignments
(define-map verifier-assignments
  { project-id: uint, milestone-id: uint }
  principal
)

;; DAO votes tracking
(define-map dao-votes
  uint
  {
    project-id: uint,
    milestone-id: uint,
    votes-for-freelancer: uint,
    votes-for-client: uint,
    total-voters: uint,
    voting-ends: uint,
    resolved: bool
  }
)

(define-data-var next-dao-vote-id uint u1)

;; Read-only functions

(define-read-only (get-approval-record (project-id uint) (milestone-id uint))
  (map-get? approval-records { project-id: project-id, milestone-id: milestone-id }))

(define-read-only (get-escalation (project-id uint) (milestone-id uint))
  (map-get? escalations { project-id: project-id, milestone-id: milestone-id }))

(define-read-only (is-trusted-verifier (verifier principal))
  (default-to false (map-get? trusted-verifiers verifier)))

(define-read-only (get-assigned-verifier (project-id uint) (milestone-id uint))
  (map-get? verifier-assignments { project-id: project-id, milestone-id: milestone-id }))

(define-read-only (get-dao-vote (vote-id uint))
  (map-get? dao-votes vote-id))

(define-read-only (is-mutually-approved (project-id uint) (milestone-id uint))
  (match (map-get? approval-records { project-id: project-id, milestone-id: milestone-id })
    record (and (get freelancer-approved record) (get client-approved record))
    false))

;; Public functions

;; Initialize approval record for milestone
(define-public (init-approval-record (project-id uint) (milestone-id uint))
  (begin
    (map-set approval-records
      { project-id: project-id, milestone-id: milestone-id }
      {
        freelancer-approved: false,
        client-approved: false,
        freelancer-approved-at: u0,
        client-approved-at: u0,
        state: APPROVAL-PENDING,
        escalated: false,
        resolution-method: RESOLUTION-NONE
      })
    (ok true)))

;; Freelancer approves milestone
(define-public (freelancer-approve (project-id uint) (milestone-id uint))
  (match (map-get? approval-records { project-id: project-id, milestone-id: milestone-id })
    record
    (begin
      (asserts! (not (get freelancer-approved record)) ERR-ALREADY-APPROVED)
      (asserts! (not (get escalated record)) ERR-ALREADY-ESCALATED)
      
      (let ((new-state (if (get client-approved record) APPROVAL-COMPLETE APPROVAL-PARTIAL)))
        (map-set approval-records
          { project-id: project-id, milestone-id: milestone-id }
          (merge record {
            freelancer-approved: true,
            freelancer-approved-at: stacks-block-height,
            state: new-state
          }))
        (ok new-state)))
    ERR-NOT-FOUND))

;; Client approves milestone
(define-public (client-approve (project-id uint) (milestone-id uint))
  (match (map-get? approval-records { project-id: project-id, milestone-id: milestone-id })
    record
    (begin
      (asserts! (not (get client-approved record)) ERR-ALREADY-APPROVED)
      (asserts! (not (get escalated record)) ERR-ALREADY-ESCALATED)
      
      (let ((new-state (if (get freelancer-approved record) APPROVAL-COMPLETE APPROVAL-PARTIAL)))
        (map-set approval-records
          { project-id: project-id, milestone-id: milestone-id }
          (merge record {
            client-approved: true,
            client-approved-at: stacks-block-height,
            state: new-state
          }))
        (ok new-state)))
    ERR-NOT-FOUND))

;; Escalate to dispute resolution
(define-public (escalate-to-resolution (project-id uint) (milestone-id uint) (reason (string-ascii 256)) (use-verifier bool))
  (match (map-get? approval-records { project-id: project-id, milestone-id: milestone-id })
    record
    (begin
      (asserts! (not (get escalated record)) ERR-ALREADY-ESCALATED)
      (asserts! (not (and (get freelancer-approved record) (get client-approved record))) ERR-INVALID-STATE)
      
      (let ((resolution-method (if use-verifier RESOLUTION-VERIFIER RESOLUTION-DAO)))
        (map-set approval-records
          { project-id: project-id, milestone-id: milestone-id }
          (merge record {
            state: APPROVAL-ESCALATED,
            escalated: true,
            resolution-method: resolution-method
          }))
        
        (map-set escalations
          { project-id: project-id, milestone-id: milestone-id }
          {
            escalated-at: stacks-block-height,
            escalated-by: tx-sender,
            reason: reason,
            verifier-assigned: none,
            dao-vote-id: none,
            resolved: false,
            resolution-decision: false
          })
        
        (ok resolution-method)))
    ERR-NOT-FOUND))

;; Assign trusted verifier to dispute
(define-public (assign-verifier (project-id uint) (milestone-id uint) (verifier principal))
  (match (map-get? escalations { project-id: project-id, milestone-id: milestone-id })
    escalation
    (begin
      (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
      (asserts! (is-trusted-verifier verifier) ERR-NO-VERIFIER)
      (asserts! (not (get resolved escalation)) ERR-INVALID-STATE)
      
      (map-set verifier-assignments
        { project-id: project-id, milestone-id: milestone-id }
        verifier)
      
      (map-set escalations
        { project-id: project-id, milestone-id: milestone-id }
        (merge escalation {
          verifier-assigned: (some verifier)
        }))
      
      (ok verifier))
    ERR-NOT-FOUND))

;; Verifier resolves dispute
(define-public (verifier-resolve (project-id uint) (milestone-id uint) (approve-freelancer bool))
  (match (map-get? escalations { project-id: project-id, milestone-id: milestone-id })
    escalation
    (match (map-get? verifier-assignments { project-id: project-id, milestone-id: milestone-id })
      assigned-verifier
      (begin
        (asserts! (is-eq tx-sender assigned-verifier) ERR-UNAUTHORIZED)
        (asserts! (not (get resolved escalation)) ERR-INVALID-STATE)
        
        (map-set escalations
          { project-id: project-id, milestone-id: milestone-id }
          (merge escalation {
            resolved: true,
            resolution-decision: approve-freelancer
          }))
        
        (match (map-get? approval-records { project-id: project-id, milestone-id: milestone-id })
          record
          (begin
            (map-set approval-records
              { project-id: project-id, milestone-id: milestone-id }
              (merge record {
                state: APPROVAL-RESOLVED
              }))
            (ok approve-freelancer))
          ERR-NOT-FOUND))
      ERR-NO-VERIFIER)
    ERR-NOT-FOUND))

;; Create DAO vote for dispute
(define-public (create-dao-vote (project-id uint) (milestone-id uint) (voting-period-blocks uint))
  (match (map-get? escalations { project-id: project-id, milestone-id: milestone-id })
    escalation
    (let ((vote-id (var-get next-dao-vote-id)))
      (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
      (asserts! (not (get resolved escalation)) ERR-INVALID-STATE)
      
      (map-set dao-votes vote-id {
        project-id: project-id,
        milestone-id: milestone-id,
        votes-for-freelancer: u0,
        votes-for-client: u0,
        total-voters: u0,
        voting-ends: (+ stacks-block-height voting-period-blocks),
        resolved: false
      })
      
      (map-set escalations
        { project-id: project-id, milestone-id: milestone-id }
        (merge escalation {
          dao-vote-id: (some vote-id)
        }))
      
      (var-set next-dao-vote-id (+ vote-id u1))
      (ok vote-id))
    ERR-NOT-FOUND))

;; Vote on DAO dispute
(define-public (dao-vote (vote-id uint) (vote-for-freelancer bool))
  (match (map-get? dao-votes vote-id)
    vote
    (begin
      (asserts! (< stacks-block-height (get voting-ends vote)) ERR-INVALID-STATE)
      (asserts! (not (get resolved vote)) ERR-INVALID-STATE)
      
      (if vote-for-freelancer
        (map-set dao-votes vote-id
          (merge vote {
            votes-for-freelancer: (+ (get votes-for-freelancer vote) u1),
            total-voters: (+ (get total-voters vote) u1)
          }))
        (map-set dao-votes vote-id
          (merge vote {
            votes-for-client: (+ (get votes-for-client vote) u1),
            total-voters: (+ (get total-voters vote) u1)
          })))
      
      (ok true))
    ERR-NOT-FOUND))

;; Finalize DAO vote
(define-public (finalize-dao-vote (vote-id uint))
  (match (map-get? dao-votes vote-id)
    vote
    (begin
      (asserts! (>= stacks-block-height (get voting-ends vote)) ERR-INVALID-STATE)
      (asserts! (not (get resolved vote)) ERR-INVALID-STATE)
      
      (let ((approve-freelancer (> (get votes-for-freelancer vote) (get votes-for-client vote))))
        (map-set dao-votes vote-id
          (merge vote { resolved: true }))
        
        (map-set escalations
          { project-id: (get project-id vote), milestone-id: (get milestone-id vote) }
          (merge (unwrap! (map-get? escalations 
            { project-id: (get project-id vote), milestone-id: (get milestone-id vote) }) 
            ERR-NOT-FOUND) {
            resolved: true,
            resolution-decision: approve-freelancer
          }))
        
        (ok approve-freelancer)))
    ERR-NOT-FOUND))

;; Add trusted verifier
(define-public (add-trusted-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set trusted-verifiers verifier true)
    (ok true)))

;; Remove trusted verifier
(define-public (remove-trusted-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set trusted-verifiers verifier false)
    (ok true)))