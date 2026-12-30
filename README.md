# 词光 · 英语学习

一个适合手机和电脑的英语词汇练习网页：单词卡、发音、例句、选择题、账号登录、云端进度、小组邀请码、每周积分榜和教师成员管理。

## 运行和配置

直接打开 index.html 可以体验单人本地模式。云端账号和小组功能需要 Supabase。

1. 在 supabase.com 创建项目。
2. 在 Supabase SQL Editor 运行 supabase/schema.sql。
3. 将 Project URL 和 anon/publishable key 填入 config.js（不要填 service_role key）。
4. 在 Authentication → URL Configuration 配好 Site URL 和 Redirect URLs。邮箱确认开关请在 Authentication → Providers → Email 设定。
5. 用静态托管发布 index.html、styles.css、app.js、config.js。

数据库启用了 Row Level Security。学生只能保存自己的学习记录；教师权限由小组成员关系校验。

## 托管和数据

仓库当前为私有。GitHub Free 的 Pages 需要公开仓库；若保持私有，需要支持私有仓库的 GitHub 计划或其他静态托管。网站不需要自定义域名，可单独下架，代码仍留在 GitHub。Supabase 免费项目可能在低活动时暂停；暂停会保留数据和设置，可在控制台恢复。重要数据请定期导出备份。
