import BuildProfile from 'BuildProfile';

/**
 * True in the AppGallery edition (release builds): Arcus only uses the local network. The web pairing,
 * web devices and Push Kit pairing are hidden and no request ever goes to the Arcus web service.
 */
export const LAN_ONLY: boolean = BuildProfile.LAN_ONLY;
