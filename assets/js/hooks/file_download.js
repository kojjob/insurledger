/**
 * FileDownload Hook
 *
 * Handles file downloads triggered from LiveView push_event.
 * Decodes base64 data and triggers browser download.
 */

/**
 * Decode base64 string to Uint8Array for binary data
 * @param {string} base64 - Base64 encoded string
 * @returns {Uint8Array} Decoded binary data
 */
function base64ToBytes(base64) {
  const binaryString = atob(base64);
  const bytes = new Uint8Array(binaryString.length);
  for (let i = 0; i < binaryString.length; i++) {
    bytes[i] = binaryString.charCodeAt(i);
  }
  return bytes;
}

/**
 * Trigger browser download with given data
 * @param {string} data - Base64 encoded file content
 * @param {string} filename - Name for downloaded file
 * @param {string} mimeType - MIME type of the file
 */
function triggerDownload(data, filename, mimeType) {
  try {
    // Decode base64 to bytes
    const bytes = base64ToBytes(data);

    // Create blob with proper MIME type
    const blob = new Blob([bytes], { type: mimeType });

    // Create download link
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = filename;

    // Append, click, and cleanup
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);

    // Revoke blob URL to free memory
    setTimeout(() => URL.revokeObjectURL(url), 100);

    console.log('📥 Downloaded:', filename);
  } catch (error) {
    console.error('Download failed:', error);
  }
}

/**
 * FileDownload LiveView Hook
 *
 * Usage in LiveView template:
 *   <div id="exports-container" phx-hook="FileDownload">
 *     ...
 *   </div>
 *
 * Server pushes:
 *   push_event(socket, "download-csv", %{
 *     data: Base.encode64(csv_content),
 *     filename: "export.csv",
 *     mime_type: "text/csv"
 *   })
 */
const FileDownload = {
  mounted() {
    // Listen for CSV download events
    this.handleEvent("download-csv", ({ data, filename, mime_type }) => {
      triggerDownload(data, filename, mime_type || "text/csv");
    });

    // Listen for generic file download events
    this.handleEvent("download-file", ({ data, filename, mime_type }) => {
      triggerDownload(data, filename, mime_type || "application/octet-stream");
    });

    console.log('📁 FileDownload hook mounted');
  },

  destroyed() {
    console.log('📁 FileDownload hook destroyed');
  }
};

export default FileDownload;
