console.log('[SR Camera] Initializing...');

const video = document.getElementById('video');
const noCamera = document.getElementById('no-camera');

function updateVideoVisibility() {
  const hasStream = !!video.srcObject;
  video.style.display = hasStream ? 'block' : 'none';
  noCamera.classList.toggle('active', !hasStream);
}

function stopCamera() {
  const stream = video.srcObject;
  if (stream) {
    stream.getTracks().forEach((track) => track.stop());
  }

  video.srcObject = null;
  updateVideoVisibility();
  console.log('[SR Camera] Stopped');
}

async function startCamera() {
  console.log('[SR Camera] Requesting camera access...');

  try {
    const stream = await navigator.mediaDevices.getUserMedia({
      video: { width: 640, height: 640, facingMode: 'user' }
    });

    video.srcObject = stream;

    const track = stream.getVideoTracks()[0];
    if (track) {
      track.onended = () => {
        stopCamera();
      };
    }

    updateVideoVisibility();
    console.log('[SR Camera] Camera started successfully');
  } catch (err) {
    console.error('[SR Camera] Error:', err);
    stopCamera();
  }
}

startCamera();

window.addEventListener('message', (event) => {
  if (event.source !== window.parent) {
    return;
  }

  const data = event.data;
  console.log('[SR Camera] Received message:', data);

  if (data === 'stop') {
    stopCamera();
    return;
  }

  if (data === 'start') {
    void startCamera();
    return;
  }

  if (!data || typeof data !== 'object') {
    return;
  }

  if (data.type === 'setShape') {
    const shape = data.shape;
    document.body.style.borderRadius = shape;
    video.style.borderRadius = shape;
    noCamera.style.borderRadius = shape;
    console.log('[SR Camera] Shape set to:', shape);
  }
});
