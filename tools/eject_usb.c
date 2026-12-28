/*
 * Tiny static helper to flip AIC8800 (a69c:5722) out of ZeroCD virtual storage
 * mode into Wi-Fi mode (a69c:88dd) on Android TV boxes without eject/sg_raw.
 *
 * Cross-compile: aarch64-linux-gnu-gcc -static -O2 eject_usb.c -o eject_usb
 * Usage:         ./eject_usb /dev/block/sda
 */
#include <fcntl.h>
#include <linux/cdrom.h>
#include <scsi/sg.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

int main(int argc, char **argv) {
    const char *dev = argc > 1 ? argv[1] : "/dev/block/sda";
    int fd = open(dev, O_RDONLY | O_NONBLOCK);
    if (fd < 0) {
        perror("open");
        return 1;
    }

    int r1 = ioctl(fd, CDROMEJECT, 0);
    printf("CDROMEJECT=%d\n", r1);

    unsigned char cdb[6] = {0x1b, 0x00, 0x00, 0x00, 0x02, 0x00};
    unsigned char sense[32] = {0};
    sg_io_hdr_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.interface_id = 'S';
    hdr.cmd_len = sizeof(cdb);
    hdr.mx_sb_len = sizeof(sense);
    hdr.dxfer_direction = SG_DXFER_NONE;
    hdr.cmdp = cdb;
    hdr.sbp = sense;
    hdr.timeout = 5000;

    int r2 = ioctl(fd, SG_IO, &hdr);
    printf("SG_IO=%d status=%d\n", r2, hdr.status);
    close(fd);
    return 0;
}
