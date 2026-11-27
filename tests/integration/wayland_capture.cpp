// SPDX-License-Identifier: MIT -- private KWin screenshot client.
#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusReply>
#include <QDBusUnixFileDescriptor>
#include <QFile>
#include <QImage>
#include <QJsonDocument>
#include <QVariantMap>
#include <future>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
int main(int argc,char**argv){
 QCoreApplication app(argc,argv);
 if(qEnvironmentVariable("MINE_ISOLATED_UI")!="1" || qEnvironmentVariable("WAYLAND_DISPLAY")!="mine-ui-test" || argc<2){fputs("private session and output required\n",stderr);return 1;}
 int fds[2];if(pipe(fds))return 2;
 auto data=std::async(std::launch::async,[fd=fds[0]]{QByteArray bytes;char chunk[65536];ssize_t n;while((n=read(fd,chunk,sizeof chunk))>0)bytes.append(chunk,n);close(fd);return bytes;});
 QDBusUnixFileDescriptor descriptor(fds[1]);close(fds[1]);QVariantMap options;options["include-shadow"]=false;options["native-resolution"]=true;
 QDBusInterface service("org.kde.KWin.ScreenShot2","/org/kde/KWin/ScreenShot2","org.kde.KWin.ScreenShot2");service.setTimeout(10000);
 QList<QVariant> args{options,QVariant::fromValue(descriptor)};QString method="CaptureWorkspace";
 if(argc>2){method="CaptureWindow";args.prepend(QString::fromUtf8(argv[2]));}
 QDBusReply<QVariantMap> reply=service.callWithArgumentList(QDBus::Block,method,args);
 if(!reply.isValid()){fprintf(stderr,"%s %s\n",qPrintable(reply.error().name()),qPrintable(reply.error().message()));_exit(3);}
 args.clear();descriptor=QDBusUnixFileDescriptor();QByteArray bytes=data.get();auto m=reply.value();int width=m["width"].toInt(),height=m["height"].toInt(),stride=m["stride"].toInt();
 if(width<=0 || height<=0 || stride<=0 || bytes.size()!=qsizetype(stride)*height){fprintf(stderr,"invalid screenshot bytes %lld %d %d %d\n",(long long)bytes.size(),width,height,stride);return 4;}
 QImage image((const uchar*)bytes.constData(),width,height,stride,QImage::Format(m["format"].toInt()));if(!image.save(QString::fromUtf8(argv[1])))return 5;
 puts(QJsonDocument::fromVariant(m).toJson(QJsonDocument::Compact).constData());return 0;
}
