/**
 * PaymentAlerts Hook
 *
 * Plays an audio chime when a new payment is received via LiveView push_event.
 * Uses Web Audio API for reliable, low-latency audio playback.
 */

// Create a reusable audio context (lazy initialization for browser compatibility)
let audioContext = null;

function getAudioContext() {
  if (!audioContext) {
    audioContext = new (window.AudioContext || window.webkitAudioContext)();
  }
  return audioContext;
}

/**
 * Generate a pleasant payment notification chime using Web Audio API
 * Creates a harmonious two-note ascending sound (C5 → E5)
 */
function playPaymentChime() {
  try {
    const ctx = getAudioContext();

    // Resume context if suspended (browser autoplay policies)
    if (ctx.state === 'suspended') {
      ctx.resume();
    }

    const now = ctx.currentTime;

    // Create oscillators for a pleasant two-note chime
    const frequencies = [523.25, 659.25]; // C5, E5 - ascending major third

    frequencies.forEach((freq, index) => {
      const oscillator = ctx.createOscillator();
      const gainNode = ctx.createGain();

      oscillator.connect(gainNode);
      gainNode.connect(ctx.destination);

      // Use sine wave for pleasant, bell-like tone
      oscillator.type = 'sine';
      oscillator.frequency.value = freq;

      // Stagger the notes slightly for musical effect
      const noteStart = now + (index * 0.15);
      const noteDuration = 0.3;

      // Envelope: quick attack, gradual decay
      gainNode.gain.setValueAtTime(0, noteStart);
      gainNode.gain.linearRampToValueAtTime(0.3, noteStart + 0.02);
      gainNode.gain.exponentialRampToValueAtTime(0.001, noteStart + noteDuration);

      oscillator.start(noteStart);
      oscillator.stop(noteStart + noteDuration);
    });

    // Add a subtle high harmonic for brightness
    const harmonicOsc = ctx.createOscillator();
    const harmonicGain = ctx.createGain();

    harmonicOsc.connect(harmonicGain);
    harmonicGain.connect(ctx.destination);

    harmonicOsc.type = 'sine';
    harmonicOsc.frequency.value = 1046.5; // C6 - one octave higher

    harmonicGain.gain.setValueAtTime(0, now);
    harmonicGain.gain.linearRampToValueAtTime(0.1, now + 0.02);
    harmonicGain.gain.exponentialRampToValueAtTime(0.001, now + 0.4);

    harmonicOsc.start(now);
    harmonicOsc.stop(now + 0.4);

  } catch (error) {
    console.warn('Audio playback failed:', error);
  }
}

/**
 * PaymentAlerts LiveView Hook
 *
 * Usage in LiveView template:
 *   <div id="payments-container" phx-hook="PaymentAlerts">
 *     ...
 *   </div>
 *
 * Server pushes:
 *   push_event(socket, "new_payment", %{amount: "100.00", reference: "PAY123"})
 */
const PaymentAlerts = {
  mounted() {
    // Listen for new payment events from the server
    this.handleEvent("new_payment", (payload) => {
      // Play the notification chime
      playPaymentChime();

      // Log the payment for debugging
      console.log('💰 New payment received:', payload.reference, 'Amount:', payload.amount);

      // Optional: Show browser notification if permission granted
      this.showBrowserNotification(payload);
    });

    // Request notification permission on mount (optional enhancement)
    this.requestNotificationPermission();
  },

  /**
   * Request browser notification permission
   * Falls back gracefully if denied or unavailable
   */
  requestNotificationPermission() {
    if ('Notification' in window && Notification.permission === 'default') {
      // Don't block on permission request - it's optional
      Notification.requestPermission().catch(() => {
        // Ignore errors - notifications are optional
      });
    }
  },

  /**
   * Show browser notification for new payments
   * Only shown if permission was granted
   */
  showBrowserNotification(payload) {
    if ('Notification' in window && Notification.permission === 'granted') {
      new Notification('New Payment Received!', {
        body: `Amount: GHS ${payload.amount}\nRef: ${payload.reference}`,
        icon: '/images/insurledger-icon.png',
        badge: '/images/insurledger-badge.png',
        tag: 'payment-' + payload.reference, // Prevent duplicate notifications
        renotify: true
      });
    }
  }
};

export default PaymentAlerts;
