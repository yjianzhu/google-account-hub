chrome.runtime.onMessage.addListener((message, _, respond) => {
  if (message.type === "GAHUB_EXTRACT_PAGE") {
    respond(captureGooglePage(document, location, true, message.expectedEmail, message.expectedSource));
  }
  return false;
});
