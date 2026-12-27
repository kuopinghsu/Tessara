# N stores to N lines of the same set, STEP bytes apart; then a fence and a check
    .section .text.init, "ax"
    .globl _start
_start:
    li   s0, 0x80100000
    li   s1, N
    li   s2, STEP
    mv   t0, s0
    mv   t1, s1
1:  sd   t1, 0(t0)
    add  t0, t0, s2
    addi t1, t1, -1
    bnez t1, 1b
    fence
    mv   t0, s0
    mv   t1, s1
2:  ld   t2, 0(t0)
    bne  t2, t1, 3f
    add  t0, t0, s2
    addi t1, t1, -1
    bnez t1, 2b
    li   t3, 1
    j    4f
3:  li   t3, 3
4:  la   t0, tohost
    sd   t3, 0(t0)
5:  j    5b
    .section .tohost, "aw", @progbits
    .align 6
    .globl tohost
tohost: .dword 0
    .align 6
    .globl fromhost
fromhost: .dword 0
