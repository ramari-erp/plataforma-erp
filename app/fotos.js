// Fotos tomadas con el celular: se reducen (lado mayor 1600 px, JPEG) antes de subirlas para que pesen ~300 KB.
export async function reducirImagen(archivo, ladoMax = 1600, calidad = 0.8) {
  if (!archivo.type.startsWith('image/') || archivo.type === 'image/gif') return archivo;
  try {
    const img = await createImageBitmap(archivo);
    const escala = Math.min(1, ladoMax / Math.max(img.width, img.height));
    const lienzo = document.createElement('canvas');
    lienzo.width = Math.round(img.width * escala);
    lienzo.height = Math.round(img.height * escala);
    lienzo.getContext('2d').drawImage(img, 0, 0, lienzo.width, lienzo.height);
    const blob = await new Promise((ok) => lienzo.toBlob(ok, 'image/jpeg', calidad));
    if (!blob || blob.size >= archivo.size) return archivo;
    return new File([blob], archivo.name.replace(/\.\w+$/, '') + '.jpg', { type: 'image/jpeg' });
  } catch {
    return archivo;   // si el navegador no puede leerla, se sube como venga
  }
}
