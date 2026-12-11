BITS 32
org 0
; HELLO JOSHUA via JoshuaOS display driver API (group 0x0F device calls)
start:
        call    .gb
.gb:    pop     ebp
        sub     ebp, .gb            ; ebp = load base (PIC)
        ; --- open display device: 0x0F020000, edx->[u32 0x401]
        push    dword 0x401
        mov     eax, 0x0F020000
        mov     edx, esp
        int     0x1f
        lea     esp, [esp+4]
        mov     ecx, 0xBAD00001
        jc      fail
        test    eax, eax
        jz      fail
        mov     [ebp+v_handle], eax
        ; --- init/enable: 0x0F100000, edx->[handle]
        push    eax
        mov     edx, esp
        mov     eax, 0x0F100000
        int     0x1f
        lea     esp, [esp+4]
        mov     [ebp+v_r10], eax
        ; --- set mode: 0x0F130000, edx->[handle, &S]
        lea     edi, [ebp+S]
        mov     word [edi+0], 15
        mov     word [edi+2], 640
        mov     word [edi+4], 480
        mov     word [edi+6], 0x1000
        mov     dword [edi+8], 0
        mov     dword [edi+12], 0
        push    edi
        push    dword [ebp+v_handle]
        mov     edx, esp
        mov     eax, 0x0F130000
        int     0x1f
        lea     esp, [esp+8]
        mov     ecx, 0xBAD00013
        jc      fail
        mov     esi, [edi+8]        ; framebuffer ptr
        mov     ecx, 0xBAD000FB
        test    esi, esi
        jz      fail
        movzx   eax, word [edi+6]
        mov     [ebp+v_pitch], eax
        movzx   eax, word [edi+0]
        add     eax, 7
        shr     eax, 3
        mov     [ebp+v_bpp], eax
        ; background: dark blue full screen
        xor     eax, eax
        xor     ebx, ebx
        mov     ecx, 640
        mov     edx, 480
        mov     edi, 0x00000010     ; blue-ish (555/565: low 5 bits)
        call    fillrect
        ; white border box
        mov     eax, 80
        mov     ebx, 170
        mov     ecx, 480
        mov     edx, 100
        mov     edi, 0x7FFF
        call    fillrect
        mov     eax, 84
        mov     ebx, 174
        mov     ecx, 472
        mov     edx, 92
        mov     edi, 0x0010
        call    fillrect
        ; text: 12 glyphs, 5x7, scale 6, advance 36
        xor     ecx, ecx            ; char idx
.ch:    cmp     ecx, msg_len
        jae     .done
        xor     edx, edx            ; row
.row:   cmp     edx, 7
        jae     .nextch
        lea     eax, [ecx*8]
        sub     eax, ecx            ; idx*7
        add     eax, edx
        movzx   eax, byte [ebp+glyphs+eax]
        push    ecx
        push    edx
        mov     [ebp+v_bits], eax
        xor     esi, esi            ; col
.col:   cmp     esi, 5
        jae     .rowend
        mov     eax, [ebp+v_bits]
        mov     ebx, 4
        sub     ebx, esi
        bt      eax, ebx
        jnc     .skip
        pushad
        ; x = 104 + idx*36 + col*6 ; y = 199 + row*6
        mov     eax, [esp+36]       ; saved ecx (idx)   (pushad=32, then edx@32, ecx@36)
        imul    eax, eax, 36
        add     eax, 104
        lea     edi, [esi*2+esi]
        lea     eax, [eax+edi*2]
        mov     ebx, [esp+32]       ; row
        lea     ebx, [ebx*2+ebx]
        add     ebx, ebx
        add     ebx, 199
        mov     ecx, 6
        mov     edx, 6
        mov     edi, 0x7FE0         ; yellow (555)
        call    fillrect
        popad
.skip:  inc     esi
        jmp     .col
.rowend:
        pop     edx
        pop     ecx
        inc     edx
        jmp     .row
.nextch:
        inc     ecx
        jmp     .ch
.done:
        mov     eax, 0x600D600D
        mov     ebx, [ebp+v_handle]
        mov     ecx, [ebp+v_pitch]
        mov     edx, [ebp+v_bpp]
        lea     edi, [ebp+S]
        mov     esi, [edi+8]
        movzx   edi, word [edi+0]
.spin:  jmp     .spin
fail:   mov     eax, 0xBAD0BAD0     ; ecx = which step
        mov     ebx, [ebp+v_handle]
.fs:    jmp     .fs

; fillrect(eax=x, ebx=y, ecx=w, edx=h, edi=color) ; uses fb/pitch/bpp
fillrect:
        pushad
        mov     [ebp+f_w], ecx
        mov     [ebp+f_c], edi
.fy:    test    edx, edx
        jz      .fend
        ; addr = fb + y*pitch + x*bpp
        mov     esi, ebx
        imul    esi, [ebp+v_pitch]
        mov     edi, eax
        imul    edi, [ebp+v_bpp]
        add     edi, esi
        lea     esi, [ebp+S]
        add     edi, [esi+8]
        mov     ecx, [ebp+f_w]
        push    eax
        mov     eax, [ebp+f_c]
        cmp     dword [ebp+v_bpp], 4
        je      .d32
        rep     stosw
        jmp     .fn
.d32:   rep     stosd
.fn:    pop     eax
        inc     ebx
        dec     edx
        jmp     .fy
.fend:  popad
        ret

align 4
v_handle: dd 0
v_r10:    dd 0
v_pitch:  dd 0
v_bpp:    dd 0
v_bits:   dd 0
f_w:      dd 0
f_c:      dd 0
S:        times 16 db 0
%include "font.inc"
