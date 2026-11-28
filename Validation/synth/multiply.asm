; Six sevens added up: 42 on the output from the 56th clock on, and the processor halted.
        ldi 0
        sta 200      ; the product
        ldi 6
        sta 201      ; how many sevens are left to add
loop:   lda 201
        jz done
        sbi 1
        sta 201
        lda 200
        adi 7
        sta 200
        jmp loop
done:   lda 200
        out
        hlt
