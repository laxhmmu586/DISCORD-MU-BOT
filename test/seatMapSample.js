// An eTerm SE screen with made-up symbols in the real layout of the 777-300ER. rows: {6:'*'} gives every seat of row 6 that symbol.
const LAYOUT=`
 F       J      1  1    2    Y 3        4     6        7
   12      67 89012567890      12345678901234 12345678901234
R                            L  V.!*.V.!VV.VV ..!VV.*V.V.VC  LR
R                            K  !.*.VV.!.*V.! !.VV.VV*.      KR
R                            J  X.!V!.!VVV.V. X.VV..VVVV..C  JR
RL *X L  L .V .K..VVV*..C L    =E============ E=============  R
R  ==      == ===========      ============== ==============  R
R  ==      == ===========    H X.!!.V.V.VVV.V .*.V.V.VV.VV.  HR
RH  X H  H .V .*V..VVV.V* H  G X.!..V.V.VVV.V .*.*V*V..V**.  GR
LD  X D  D .V V*V..V.V.V* D  F X!.!..V.VVV.V. ...V*K*..V*VV  FL
L  ==      == ===========    D X.!.!V..VVV.VV ..V.VV..V.V.!  DL
L  ==      == ===========      ============== :=============  L
LA *X A  A .V .V.*.VV...C A    =E==========:= E=============  L
L                            C  X!V!V.VVV.V.. X.V.V..VV.V..X CL
L                            B  X.*!V.V.V.V.W X.V.VK*V.      BL
L                            A  X.V*.$VVV.V.. X.V.VV.V..VV.C AL`.split('\n').slice(1);
const column=row=>{let tens='';for(let at=0;at<LAYOUT[1].length;at++){const mark=LAYOUT[0][at]||' ';if(/[FJY]/.test(mark))tens='';else if(/\d/.test(mark))tens=mark;if(/\d/.test(LAYOUT[1][at])&&tens+LAYOUT[1][at]===String(row))return at;}throw Error('No row '+row);};
module.exports=(day,time='06:06:39',rows={},flight='MU586')=>{
 const lines=LAYOUT.map((line,index)=>{for(const [row,symbol] of Object.entries(rows)){const at=column(row);if(index>1&&/[^\s=:]/.test(line[at]||' '))line=line.slice(0,at)+symbol+line.slice(at+1);}return line.padEnd(80);});
 return `20${day.slice(5)} ${day.slice(2,5)} ${day.slice(0,2)}, Friday, ${time}\n>SE*\n SE:${flight}/${day}/*LAXPVG  CNF/F6J52Y258                        777/773L        \n${lines.join('\n')}\n`;
};
