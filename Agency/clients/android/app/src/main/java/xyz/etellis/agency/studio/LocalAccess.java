package xyz.etellis.agency.studio;

import java.net.InetAddress;
import java.net.URI;
import java.net.UnknownHostException;
import java.util.Locale;

/** Use on the I/O executor before the first connection. No LAN discovery. */
final class LocalAccess {
    private LocalAccess() {}

    static boolean nearby(String origin) {
        String host=URI.create(origin).getHost().toLowerCase(Locale.ROOT);
        if(host.startsWith("[") && host.endsWith("]")) host=host.substring(1,host.length()-1);
        while(host.endsWith("."))host=host.substring(0,host.length()-1);
        if(host.equals("localhost") || host.equals("::1") || host.equals("127.0.0.1"))return false;
        // .local itself needs permission for mDNS. Avoid resolving it first.
        if(host.endsWith(".local") || host.endsWith(".lan") || host.endsWith(".home.arpa")
                || (host.indexOf('.')<0 && host.indexOf(':')<0))return true;
        try {
            // Check split DNS as well as literal private IPv4/IPv6 origins.
            for(InetAddress address:InetAddress.getAllByName(host)) {
                if(address.isLoopbackAddress())continue;
                byte[] bytes=address.getAddress();
                if(address.isSiteLocalAddress()||address.isLinkLocalAddress()||
                        (bytes.length==16 && (bytes[0]&0xfe)==0xfc))return true;
            }
        } catch(UnknownHostException ignored) {
            // A public lookup failure is not a reason to ask for Nearby devices.
        }
        return false;
    }
}
