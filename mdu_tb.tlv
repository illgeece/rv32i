\m4_TLV_version 1d: tl-x.org
\SV
   m4_makerchip_module   
   function automatic logic [31:0] ref_mdu(input logic [2:0] f3, input logic [31:0] a, input logic [31:0] b);
      longint sa = $signed(a);
      longint sb = $signed(b);
      longint unsigned ua = a;
      longint unsigned ub = b;
      case (f3)
         3'b000: return 32'(sa*sb);
         3'b001: return 32'((sa*sb) >>> 32);
         3'b010: return 32'((sa*longint'(ub)) >>> 32);
         3'b011: return 32'((ua * ub) >> 32);
         3'b100: return (b==0) ? 32'hFFFF_FFFF : 32'(sa/sb);
         3'b101: return (b==0) ? 32'hFFFF_FFFF : a/b;
         3'b110: return (b==0) ? a : 32'(sa%sb); 
         default: return (b==0) ? a : a%b; 
      endcase
   endfunction
   function automatic logic [31:0] corner(input logic [2:0] i);
      case(i)
         3'd0: return 32'h0000_0000;
         3'd1: return 32'h0000_0001;
         3'd2: return 32'hFFFF_FFFF;
         3'd3: return 32'h8000_0000;
         3'd4: return 32'h7FFF_FFFF;
         3'd5: return 32'hFFFF_FFFE;
         3'd6: return 32'h0000_0002;
         default: return 32'h0001_0000;
      endcase
   endfunction

\TLV mdu(/_top, /_mdu, $_start, $_op, $_a, $_b, $_ack)
   /_name
      
      
\TLV
   |tb
      @1
         `BOGUS_USE($reset)
         $reset = *reset;
         //two LSFRs with different seeds
         $ra[31:0] = $reset ? 32'hACE1_2345 : {>>1$ra[30:0], >>1$ra[31] ^ >>1$ra[21] ^ >>1$ra[1] ^ >>1$ra[0]};
         $rb[31:0] = $reset ? 32'h1357_9BDF : {>>1$rb[30:0], >>1$rb[31] ^ >>1$rb[21] ^ >>1$rb[1] ^ >>1$rb[0]};
         $n_issued[15:0] = $reset ? 16'b0 : >>1$n_missed + {15'b0 + >>1$start};
         $exhaustive = $n_issued < 16'd512;
         $op[2:0] = $exhaustive ? $n_issued[8:6] : $ra[2:0];
         $a[31:0] = $exhaustive ? corner($n_issued[5:3]) : ($ra[4:3] == 2'b00) ? corner($ra[7:5]) : $ra;
         $b[31:0] = $exhaustive ? corner($n_issued[2:0]) : ($rb[4:3] == 2'b00) ? corner($rb[7:5]) : $rb;
         $start = !$reset && /_name$ready && ($n_issued < 16'd20000);
         //scoreboard: one op in motion so regs hold expectation & stimulus 
         $exp[31:0] = $start ? ref_mdu($op, $a, $b) : $RETAIN;
         $OpQ[2:0] <= $start ? $op : $RETAIN;
         $AQ[31:0] <= $start ? $a : $RETAIN;
         $BQ[31:0] <= $start ? $b : $RETAIN;
         //random consume delay makes sure done holds until ack
         $ack = /_name$done && $rb[9];
         $mismatch = $ack && (/_name$rslt != $exp);
         $n_checked[15:0] = $reset ? 16'b0 : >>1$n_checked + {15'b0, >>1$ack};
         //TODO: fail if $done has not risen after 64 cycles after $start
         $op_outstanding = $start ? 1'b1 : $ack ? : 1'b0; 
         $cc_from_send[15:0] = ($start || /_name$done) ? 16'b0 : (>>1$cc_from_send + 1'b1);
         m4+mdu(|tb, /_name, $start, $op, $a, $b, $ack)
         \SV_plus
            always_ff @(posedge clk) if ($mismatch)
               \$display("MDU MISMATCH op=\%0d a=\%08h b=\%08h got=\%08h exp=\%08h", $op_q, $AQ, $BQ, /_name$rslt, $exp);
         *passed = $n_checked == 16'd20000;
         *failed = $mismatch || ($cc_from__send > 16'd64);
\SV
   endmodule
