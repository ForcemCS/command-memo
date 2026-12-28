使用curl下载内容到特定的目录
```
curl --silent -Lo /tmp/vault.zip  https://xxxx.zip
```
jq命令格式化输出
```
ault read -format=json sys/auth | jq '.data | map_values({type, default_lease_ttl: .config.default_lease_ttl})'
```
找出某个端口被占用的进程
```
ss -tnulp  |grep :53
```
生成32位的随机密钥并进行base64编码
```
head -c 32 /dev/urandom | base64
```
删除 /usr/local/bin 下指向 percona-xtrabackup-2.4/bin 的所有软链接
```
find /usr/local/bin -type l -lname '*percona-xtrabackup-2.4/bin/*' -delete
```
rsync
```
rsync -av --info=progress2 -e "ssh -p 3112" core-skynet-1-1763712241 root@10.10.0.xx:/root/skynet/

```
快捷命令
```
sudo tee /usr/local/bin/mysql-cli >/dev/null <<'EOF'
#!/bin/bash
docker run --rm -it mysql:5.7 mysql "$@"
EOF
```
检查容器是否在同一个网络
```
docker inspect -f '{{range .NetworkSettings.Networks}}{{.NetworkID}}{{end}}' 8492c130b23f
```
搜索最近 10 分钟内被修改过、且体积大于 500M 的文件
```
find / -type f -mmin -10 -size +500M
```
sudo执行整个命令
```
sudo bash -c "nohup ./nats-server > nats.log 2>&1 &"
pgrep -af nats
```
重启容器
```
docker ps -a -q  -f  status=exited  | xargs -r doccker restart 
```
删除当前目录下的特定文件
```
find . -mindepth 1   ! -name '.gocache'   ! -name '.gomodcache'   -exec rm -rf {} +
```
获取ip地址
```
ip -4 addr show ens33 | awk '/inet/ {print $2}' |cut -d/ -f1
```
删除目录下的文件夹
```
find /var/local/ -maxdepth 1 -type d -name 'game-log-4*' -exec rm -rf -- {} +
```
查找大目录
```
sudo du   -xhd1  /var    2>/dev/null   |sort -h
```
查看根目录下占用最大的目录
```
du -h --max-depth=1 -x / 2>/dev/null | sort -hr
```
