const zlib=require("zlib"),net=require("net");const [enc,mode]=process.argv.slice(2);
const f=enc=="gzip"?zlib.gzipSync(Buffer.from('{"a":1}')):zlib.deflateSync(Buffer.from('{"a":1}'));const t=Buffer.from("TRAILING-GARBAGE");
const ch=b=>Buffer.concat([Buffer.from(b.length.toString(16)+"\r\n"),b,Buffer.from("\r\n")]);
const s=net.connect(18087,"127.0.0.1",()=>{s.write(`POST /nope HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Encoding: ${enc}\r\nTransfer-Encoding: chunked\r\n\r\n`);
if(mode=="TRAIL1"){s.write(Buffer.concat([ch(Buffer.concat([f,t])),Buffer.from("0\r\n\r\n")]))}else{s.write(ch(f));setTimeout(()=>s.write(Buffer.concat([ch(t),Buffer.from("0\r\n\r\n")])),500)}});
s.on("data",d=>{console.log(enc,mode,"응답:",d.toString().split("\r\n")[0])});s.on("error",e=>console.log(enc,mode,"연결 오류",e.code));setTimeout(()=>process.exit(0),2000);
