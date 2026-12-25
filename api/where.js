// The visitor's approximate place, worked out by the host from the internet address. Used for the staff sign-in log.
module.exports = (req, res) => {
  const h = k => { try { return decodeURIComponent(req.headers['x-vercel-ip-' + k] || '').slice(0, 60); } catch (_) { return ''; } };
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Type', 'application/json');
  res.end(JSON.stringify({ city: h('city'), country: h('country') }));
};
