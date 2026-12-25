; x64call.asm - x64 helpers for the foreign function interface (dll.cc)
;
; uint64_t xyzzy_x64_call (FARPROC proc, const uint64_t *args,
;                          size_t nargs, uint64_t *xmm0)
;
;   Calls PROC with NARGS 8-byte argument slots taken from ARGS.  The first
;   four slots are loaded into both RCX/RDX/R8/R9 and XMM0-XMM3, so that
;   integer, pointer and floating point parameters all receive the right
;   value (variadic callees also expect floating point values in both).
;   The remaining slots are passed on the stack after the 32-byte home area.
;   Returns RAX and stores XMM0 to *XMM0 (for float/double results).
;
; void xyzzy_x64_c_callable_entry ()
;
;   Jumped to (not called) from the stub of a c-callable object with
;   R10 = the c-callable object.  Saves the register arguments and calls
;
;     uint64_t xyzzy_x64_c_callable_dispatch (lisp cc, const uint64_t *iargs,
;                                             const uint64_t *xargs)
;
;   IARGS points to the caller's home area, which is followed by the stack
;   arguments, so IARGS[i] is the i-th integer argument.  XARGS holds
;   XMM0-XMM3.  The result is returned in both RAX and XMM0.

extern xyzzy_x64_c_callable_dispatch:proc

.code

xyzzy_x64_call proc frame
        push    rbp
        .pushreg rbp
        push    rbx
        .pushreg rbx
        push    rsi
        .pushreg rsi
        mov     rbp, rsp
        .setframe rbp, 0
        .endprolog

        mov     rbx, r9                 ; xmm0 result pointer (non-volatile)
        mov     r10, rcx                ; proc
        mov     rsi, rdx                ; args

        ; Reserve max(nargs, 4) slots rounded up to an even number,
        ; which keeps RSP 16-byte aligned at the call.
        mov     rax, r8
        cmp     rax, 4
        jae     @F
        mov     rax, 4
@@:
        inc     rax
        and     rax, -2
        shl     rax, 3
        sub     rsp, rax

        xor     rax, rax
copy_loop:
        cmp     rax, r8
        jae     copy_done
        mov     rcx, [rsi + rax * 8]
        mov     [rsp + rax * 8], rcx
        inc     rax
        jmp     copy_loop
copy_done:
        mov     rcx, [rsp]
        mov     rdx, [rsp + 8]
        mov     r8, [rsp + 16]
        mov     r9, [rsp + 24]
        movq    xmm0, rcx
        movq    xmm1, rdx
        movq    xmm2, r8
        movq    xmm3, r9
        call    r10

        movq    qword ptr [rbx], xmm0

        lea     rsp, [rbp]
        pop     rsi
        pop     rbx
        pop     rbp
        ret
xyzzy_x64_call endp

xyzzy_x64_c_callable_entry proc frame
        ; Spill the register arguments to the home area provided by the caller.
        mov     [rsp + 8], rcx
        mov     [rsp + 16], rdx
        mov     [rsp + 24], r8
        mov     [rsp + 32], r9
        ; 32: home area for the dispatch call, 32: XMM0-XMM3, 8: alignment
        sub     rsp, 72
        .allocstack 72
        .endprolog

        movsd   qword ptr [rsp + 32], xmm0
        movsd   qword ptr [rsp + 40], xmm1
        movsd   qword ptr [rsp + 48], xmm2
        movsd   qword ptr [rsp + 56], xmm3
        mov     rcx, r10                ; c-callable object
        lea     rdx, [rsp + 80]         ; iargs (caller's home area)
        lea     r8, [rsp + 32]          ; xargs
        call    xyzzy_x64_c_callable_dispatch
        movq    xmm0, rax

        add     rsp, 72
        ret
xyzzy_x64_c_callable_entry endp

end
