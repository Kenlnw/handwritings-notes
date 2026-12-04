export async function exportNoteSvg(notePath: string, svgContent: string): Promise<void> {
  const fileName = notePath.split('/').pop() || 'note.svg';
  const blob = new Blob([svgContent], { type: 'image/svg+xml;charset=utf-8' });
  const file = new File([blob], fileName, { type: 'image/svg+xml' });

  const nav = navigator as Navigator & {
    canShare?: (data: ShareData) => boolean;
    share?: (data: ShareData) => Promise<void>;
  };

  if (typeof nav.share === 'function' && typeof nav.canShare === 'function') {
    try {
      if (nav.canShare({ files: [file] })) {
        await nav.share({ files: [file], title: fileName });
        return;
      }
    } catch (err) {
      // User cancelled share sheet; don't force download
      if (err instanceof Error && err.name === 'AbortError') {
        return;
      }
    }
  }

  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = fileName;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export async function readImportedSvgFiles(
  fileList: FileList | File[]
): Promise<Array<{ name: string; svg: string }>> {
  const results: Array<{ name: string; svg: string }> = [];
  for (const file of Array.from(fileList)) {
    if (!file.name.toLowerCase().endsWith('.svg')) continue;
    const svg = await file.text();
    results.push({ name: file.name, svg });
  }
  return results;
}
