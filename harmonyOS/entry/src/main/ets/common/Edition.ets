import BuildProfile from 'BuildProfile';

/**
 * True in the AppGallery edition (release builds): Arcus only uses the local network. The web pairing,
 * web devices and Push Kit pairing are hidden and no request ever goes to the Arcus web service.
 */
export const LAN_ONLY: boolean = BuildProfile.LAN_ONLY;

/**
 * False in the AppGallery edition: for an app with a chat the store requires real-name accounts, a report channel and
 * a public security assessment. That edition only sends files and clipboard text; conversations are neither shown
 * nor received, and files sent from a conversation on another device are treated like any other files.
 */
export const CHAT: boolean = !LAN_ONLY;
