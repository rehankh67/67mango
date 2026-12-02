const fs=require('fs');global.app={mode:()=>{},say:()=>{},option:()=>+process.argv[2]||0.5,storage:()=>0,call:()=>({text:''})};
global.G={mn:2,a:0.18,b:0.4,cut:0.7,st:0.25,cr:1.2};eval(fs.readFileSync(''+process.argv[3]+'','utf8')+';global.run=run;global.onStroke=onStroke;');run({});
const S=JSON.parse(fs.readFileSync(''+__dirname+'/rehan-strokes.json'));
const want={};[6,7,8,9,10,11,12,14,15,16,17,18,19,25,26,27,28,29].forEach(i=>want[i]='Resistor');[20,22,23,24].forEach(i=>want[i]='-');[30,31,33,47,48,49,50,51,52,53,54,55,56,57,58,59].forEach(i=>want[i]='Inductor');
let good=0,miss=[];for (const k of Object.keys(want).map(Number)){const r=onStroke({points:S[k].points.map(p=>[p[0],p[1]]),recent:[],ends:[]});let got=r?r.label:'-';if(got=='Wire')got='-';if(got==want[k])good++;else miss.push(k+':'+got)}
console.log(good,'/',Object.keys(want).length,miss.join(' '))
