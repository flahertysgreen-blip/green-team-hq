async function uploadVisitPhotos(input,db,stillCurrent){
 const files=Array.from(input.files);
 if(!files.length)return;
 const note=input.parentElement.querySelector('small');
 if(files.length>6){note.textContent='Choose up to six photos.';return}
 input.disabled=true;let count=0;
 try{
  for(const file of files){
   if(!file.type.startsWith('image/')||file.type.includes('svg')||file.size>20000000)throw Error('Choose a camera photo under 20 MB.');
   note.textContent='Saving photo '+(count+1)+'…';
   const img=await createImageBitmap(file);
   const scale=Math.min(1,1280/Math.max(img.width,img.height)),canvas=document.createElement('canvas');
   canvas.width=Math.round(img.width*scale);canvas.height=Math.round(img.height*scale);
   canvas.getContext('2d').drawImage(img,0,0,canvas.width,canvas.height);img.close();
   let photo=canvas.toDataURL('image/jpeg',0.78).split(',')[1];
   if(photo.length>550000)photo=canvas.toDataURL('image/jpeg',0.5).split(',')[1];
   if(!stillCurrent())return;
   const {error}=await db.rpc('hq_add_after_photo',{visit:input.dataset.visit,photo});
   if(error)throw Error(error.message);
   count++;
  }
  note.textContent=count+' saved for owner review. Nothing sent.';
 }catch(e){note.textContent=count+' saved. Upload stopped. '+e.message}
 finally{input.value='';input.disabled=false}
}
