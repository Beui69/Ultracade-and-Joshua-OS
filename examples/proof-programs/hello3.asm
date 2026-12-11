BITS 32
org 0
; ring-3 safe: trigger kernel reboot via int 0x1f group0/func5.
; If our code runs, the machine reboots (unambiguous, no hw access).
        mov     eax, 0x00050000
        int     0x1f
spin:   jmp     spin
